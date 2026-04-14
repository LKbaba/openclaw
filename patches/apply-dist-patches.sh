#!/bin/bash
# ============================================================
# OpenClaw dist 补丁应用脚本
# 适用版本: v2026.4.14
# 维护者: LKbaba (Loki White)
#
# 用途：在切换到新版 dist/ 后重新应用本地补丁
# 使用：cd openclaw && bash patches/apply-dist-patches.sh
#
# 当前包含补丁（v4.14）：
#   补丁 B - memory embedding 代理注入 (proxy: "env")
#           解决中国网络环境下 embedding 请求无法走代理的问题
#           目标文件：embedding-provider-*.js（v4.14 新文件，替代原 memory-core-host-engine-embeddings-*.js）
#
# 已从脚本中移除的补丁（v4.14 已原生修复）：
#   补丁 I - chokidar v5 glob 路径修复（v4.14 的 manager-*.js 已使用 path.join(dir,"memory") 不再用 glob）
#   补丁 J - session reset 修复 (PR #66073 已合入 v4.14)
#   补丁 K - 工具 required 参数修复 (v4.14 的 auth-profiles-*.js 已有 splice(idx,1,alias))
#   补丁 L - Kimi 流式解析修复 (PR #54491 已合入 v4.14)
#
# 升级历史：
#   v3.28 → 5 个补丁 (B/I/J/K/L)
#   v4.14 → 1 个补丁 (仅 B)
# ============================================================

set -euo pipefail

# 颜色输出
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # 无颜色

# 切换到脚本所在目录的上级（openclaw 根目录）
SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
OPENCLAW_DIR="$(dirname "$SCRIPT_DIR")"
cd "$OPENCLAW_DIR"

echo -e "${YELLOW}=== OpenClaw dist 补丁应用脚本 (v4.14) ===${NC}"
echo "工作目录: $OPENCLAW_DIR"
echo ""

# ============================================================
# 环境检查
# ============================================================

if [ ! -d "dist" ]; then
    echo -e "${RED}错误：dist/ 目录不存在，请先确认已切换到正确分支或已构建 dist${NC}"
    exit 1
fi

PATCHED_COUNT=0
SKIPPED_COUNT=0
FAILED_COUNT=0

# ============================================================
# 补丁 B：memory embedding 代理注入
# 目标：embedding-provider-*.js 中的 withRemoteHttpResponse 函数
# 将 fetchWithSsrFGuard 调用加入 proxy: "env" 参数，让 embedding 请求走系统代理
#
# 原理：中国网络环境需要代理访问 OpenRouter embedding API。
#       fetchWithSsrFGuard 在 proxy:"env" + dangerouslyAllowEnvProxyWithoutPinnedDns:true
#       时会读取 HTTPS_PROXY/HTTP_PROXY 环境变量来发起请求。
# ============================================================

echo -e "${YELLOW}[1/1] 正在应用补丁 B（memory embedding 代理注入）...${NC}"
echo ""

# 搜索特征字符串：包含 withRemoteHttpResponse 函数且有 auditContext:"memory-remote"
# 不依赖文件名（文件名含 hash，每次构建可能不同）
PATCH_B_SEARCH='auditContext: "memory-remote"'
PATCH_B_APPLIED='proxy: "env"'

TARGET_FILES=$(grep -rl 'withRemoteHttpResponse' dist/*.js 2>/dev/null | \
    xargs grep -l 'auditContext: "memory-remote"' 2>/dev/null || true)

if [ -z "$TARGET_FILES" ]; then
    # 回退搜索：直接找 auditContext: "memory-remote" 在 embedding 相关文件中
    TARGET_FILES=$(grep -rl 'auditContext: "memory-remote"' dist/*.js 2>/dev/null | \
        xargs grep -l 'fetchWithSsrFGuard\|embedding' 2>/dev/null | head -3 || true)
fi

if [ -z "$TARGET_FILES" ]; then
    # 检查是否已经打过补丁
    ALREADY_PATCHED=$(grep -rl 'proxy: "env"' dist/*.js 2>/dev/null | \
        xargs grep -l 'memory-remote' 2>/dev/null || true)
    if [ -n "$ALREADY_PATCHED" ]; then
        echo -e "${GREEN}检测到补丁 B 已应用，无需重复操作。${NC}"
        echo "  已应用文件：$ALREADY_PATCHED"
        SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
    else
        echo -e "${RED}未找到补丁 B 目标文件。可能原因：${NC}"
        echo "  1. v4.14 之后的新版本对此文件做了重构（需要手动检查）"
        echo "  2. dist/ 目录内容不正确（请确认 dist/ 来自 v4.14）"
        echo "  排查命令：grep -rl 'auditContext' dist/*.js | head -5"
        FAILED_COUNT=$((FAILED_COUNT + 1))
    fi
else
    FILE_COUNT=$(echo "$TARGET_FILES" | wc -l | tr -d ' ')
    echo "  找到 $FILE_COUNT 个目标文件"

    for FILE in $TARGET_FILES; do
        FILENAME=$(basename "$FILE")
        echo -n "  处理 $FILENAME ... "

        # 检查是否已经打过补丁
        if grep -q 'proxy: "env"' "$FILE" 2>/dev/null; then
            echo -e "[B:已存在] ${YELLOW}(跳过)${NC}"
            SKIPPED_COUNT=$((SKIPPED_COUNT + 1))
            continue
        fi

        # 检查目标字符串是否存在
        if ! grep -q 'auditContext: "memory-remote"' "$FILE" 2>/dev/null; then
            echo -e "[B:目标字符串变化] ${RED}(跳过，需要手动检查)${NC}"
            FAILED_COUNT=$((FAILED_COUNT + 1))
            continue
        fi

        # 创建备份
        if [ ! -f "${FILE}.bak.pre-patch-b" ]; then
            cp "$FILE" "${FILE}.bak.pre-patch-b"
        fi

        # 注入代理参数：在 auditContext: "memory-remote" 后添加 proxy 配置
        # 使用 sed 单行替换，通过特殊字符标记换行
        # 注意：dist 文件使用 \t（tab）缩进，需要保持格式一致
        sed -i.tmp 's/auditContext: "memory-remote"/auditContext: "memory-remote",\
\t\tproxy: "env",\
\t\tdangerouslyAllowEnvProxyWithoutPinnedDns: true/g' "$FILE"
        rm -f "${FILE}.tmp"

        # 验证补丁是否成功应用
        if grep -q 'proxy: "env"' "$FILE" 2>/dev/null; then
            PATCHED_COUNT=$((PATCHED_COUNT + 1))
            echo -e "[B:已应用] ${GREEN}✓${NC}"
        else
            echo -e "[B:失败] ${RED}✗${NC}"
            # 还原备份
            cp "${FILE}.bak.pre-patch-b" "$FILE"
            FAILED_COUNT=$((FAILED_COUNT + 1))
        fi
    done
fi

echo ""
echo "============================================================"
echo -e "补丁应用完成："
echo -e "  ${GREEN}已应用: $PATCHED_COUNT 个文件${NC}"
echo -e "  ${YELLOW}已跳过: $SKIPPED_COUNT 个文件（已是最新）${NC}"
if [ $FAILED_COUNT -gt 0 ]; then
    echo -e "  ${RED}失败: $FAILED_COUNT 个文件${NC}"
    echo ""
    echo -e "${RED}存在失败项，请手动检查！${NC}"
    exit 1
fi
echo "============================================================"
echo ""
echo -e "${BLUE}提示：如需还原补丁，可用 .bak.pre-patch-b 备份文件${NC}"
echo "  示例：for f in dist/*.bak.pre-patch-b; do [ -f \"\$f\" ] && cp \"\$f\" \"\${f%.bak.pre-patch-b}\"; done"
