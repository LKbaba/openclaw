#!/bin/bash
# ============================================================
# OpenClaw dist 补丁应用脚本
# 适用版本: v2026.3.13-1
# 维护者: LKbaba (Loki White)
#
# 用途：在 pnpm install / pnpm build 覆盖 dist/ 后重新应用补丁
# 使用：cd openclaw && bash patches/apply-dist-patches.sh
#
# 包含补丁：
#   补丁 B - memory embedding 代理注入 (proxy: "env")
#           解决中国网络环境下 embedding 请求无法走代理的问题
#   补丁 I - chokidar v5 glob 路径兼容修复
#           解决 chokidar v5 不支持 glob 路径导致 memory/ 子目录文件无法被 watch 的问题
# ============================================================

set -euo pipefail

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # 无颜色

# 切换到脚本所在目录的上级（openclaw 根目录）
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OPENCLAW_DIR="$(dirname "$SCRIPT_DIR")"
cd "$OPENCLAW_DIR"

echo -e "${YELLOW}=== OpenClaw dist 补丁应用脚本 ===${NC}"
echo "工作目录: $OPENCLAW_DIR"
echo ""

# ============================================================
# 查找需要补丁的 dist 文件
# 通过搜索特征字符串来定位文件，不依赖文件名（文件名含 hash，每次构建会变）
# ============================================================

# 补丁 B 的特征字符串（未打补丁时的原始代码）
PATCH_B_SEARCH='auditContext: params.auditContext ?? "memory-remote"'
# 补丁 B 已打补丁后的特征字符串（用于检测是否已应用）
PATCH_B_APPLIED='proxy: "env"'

# 补丁 I 的特征字符串（未打补丁时的原始代码）
PATCH_I_SEARCH_1='path.join(this.workspaceDir, "memory", "**", "*.md")'
PATCH_I_SEARCH_2='watchPaths.add(path.join(entry, "**", "*.md"))'

PATCHED_COUNT=0
SKIPPED_COUNT=0
FAILED_COUNT=0

echo -e "${YELLOW}[1/2] 正在查找需要补丁的 dist 文件...${NC}"

# 查找包含补丁 B 特征字符串的所有 JS 文件
TARGET_FILES=$(grep -rl 'auditContext: params.auditContext ?? "memory-remote"' dist/*.js 2>/dev/null || true)

if [ -z "$TARGET_FILES" ]; then
    echo -e "${RED}未找到包含目标字符串的 dist 文件。可能：${NC}"
    echo "  1. dist 文件名已变更（新版本构建）"
    echo "  2. 补丁已经应用过了"
    echo "  3. dist/ 目录不存在"

    # 检查是否已经打过补丁
    ALREADY_PATCHED=$(grep -rl 'proxy: "env"' dist/*.js 2>/dev/null || true)
    if [ -n "$ALREADY_PATCHED" ]; then
        echo -e "${GREEN}检测到补丁已应用，无需重复操作。${NC}"
        exit 0
    fi

    echo -e "${RED}请检查 dist/ 目录是否存在且包含正确的构建产物。${NC}"
    exit 1
fi

FILE_COUNT=$(echo "$TARGET_FILES" | wc -l | tr -d ' ')
echo "找到 $FILE_COUNT 个目标文件"
echo ""

# ============================================================
# 应用补丁
# ============================================================

echo -e "${YELLOW}[2/2] 正在应用补丁...${NC}"
echo ""

for FILE in $TARGET_FILES; do
    FILENAME=$(basename "$FILE")
    echo -n "  处理 $FILENAME ... "

    # 创建备份
    if [ ! -f "${FILE}.bak.pre-patch-bi" ]; then
        cp "$FILE" "${FILE}.bak.pre-patch-bi"
    fi

    CHANGES=0

    # --- 补丁 B: 注入代理配置 ---
    # 将 auditContext: params.auditContext ?? "memory-remote"
    # 改为 auditContext: params.auditContext ?? "memory-remote",
    #      proxy: "env",
    #      dangerouslyAllowEnvProxyWithoutPinnedDns: true
    if grep -q 'proxy: "env"' "$FILE" 2>/dev/null; then
        echo -n "[B:已存在] "
    else
        # 使用 sed 进行替换
        # 注意：macOS sed 和 GNU sed 语法差异，使用兼容写法
        sed -i.tmp 's/auditContext: params.auditContext ?? "memory-remote"/auditContext: params.auditContext ?? "memory-remote",\
\t\tproxy: "env",\
\t\tdangerouslyAllowEnvProxyWithoutPinnedDns: true/g' "$FILE"
        rm -f "${FILE}.tmp"

        if grep -q 'proxy: "env"' "$FILE" 2>/dev/null; then
            CHANGES=$((CHANGES + 1))
            echo -n "[B:已应用] "
        else
            echo -n "[B:失败] "
            FAILED_COUNT=$((FAILED_COUNT + 1))
        fi
    fi

    # --- 补丁 I: 修复 chokidar v5 glob 路径 ---
    # 修复 1: path.join(..., "memory", "**", "*.md") → path.join(..., "memory")
    if grep -q 'path.join(this.workspaceDir, "memory", "\*\*", "\*.md")' "$FILE" 2>/dev/null; then
        sed -i.tmp 's/path\.join(this\.workspaceDir, "memory", "\*\*", "\*\.md")/path.join(this.workspaceDir, "memory")/g' "$FILE"
        rm -f "${FILE}.tmp"
        CHANGES=$((CHANGES + 1))
        echo -n "[I-1:已应用] "
    else
        echo -n "[I-1:已存在] "
    fi

    # 修复 2: watchPaths.add(path.join(entry, "**", "*.md")) → watchPaths.add(entry)
    if grep -q 'watchPaths.add(path.join(entry, "\*\*", "\*.md"))' "$FILE" 2>/dev/null; then
        sed -i.tmp 's/watchPaths\.add(path\.join(entry, "\*\*", "\*\.md"))/watchPaths.add(entry)/g' "$FILE"
        rm -f "${FILE}.tmp"
        CHANGES=$((CHANGES + 1))
        echo -n "[I-2:已应用] "
    else
        echo -n "[I-2:已存在] "
    fi

    if [ $CHANGES -gt 0 ]; then
        PATCHED_COUNT=$((PATCHED_COUNT + 1))
        echo -e "${GREEN}✓${NC}"
    else
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
        echo -e "${YELLOW}(跳过，已是最新)${NC}"
    fi
done

echo ""
echo "============================================================"
echo -e "补丁应用完成："
echo -e "  ${GREEN}已补丁: $PATCHED_COUNT 个文件${NC}"
echo -e "  ${YELLOW}已跳过: $SKIPPED_COUNT 个文件（已是最新）${NC}"
if [ $FAILED_COUNT -gt 0 ]; then
    echo -e "  ${RED}失败: $FAILED_COUNT 个文件${NC}"
fi
echo "============================================================"
echo ""
echo "提示：如需还原补丁，可用 .bak.pre-patch-bi 备份文件"
echo "  示例: for f in dist/*.bak.pre-patch-bi; do cp \"\$f\" \"\${f%.bak.pre-patch-bi}\"; done"
