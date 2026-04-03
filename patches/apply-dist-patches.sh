#!/bin/bash
# ============================================================
# OpenClaw dist 补丁应用脚本
# 适用版本: v2026.3.13-1 / v2026.3.28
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
#   补丁 J - session reset 修复 (cherry-pick from v4.1 6c3eea3ce9)
#           防止心跳/cron/exec 事件触发 evaluateSessionFreshness 导致 session 被重置（"失忆"问题）
#   补丁 K - 工具 required 参数修复 (GitHub #37645)
#           patchToolSchemaForClaudeCompatibility 添加别名时清空了 required[]，
#           导致非 Claude 模型（如 Kimi K2.5）认为所有参数可选，发送空 {} 参数
#   补丁 L - Kimi 流式解析修复 (backport PR #54491)
#           tryParseMalformedToolCallArguments 合法 JSON 解析成功后返回 undefined，
#           触发 clearToolCallArgumentsInMessage 清空参数为 {}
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

echo -e "${YELLOW}[1/6] 正在查找需要补丁的 dist 文件...${NC}"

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

echo -e "${YELLOW}[2/6] 正在应用补丁 B/I（合并目标文件）...${NC}"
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
# ============================================================
# 补丁 J: 防止心跳/cron/exec 事件触发 session reset
# 目标：initSessionState 函数中的 evaluateSessionFreshness 调用
# ============================================================

echo ""
echo -e "${YELLOW}[3/6] 正在应用补丁 J（session reset 修复）...${NC}"

# 补丁 J 特征：initSessionState 中的 evaluateSessionFreshness
PATCH_J_SEARCH='const freshEntry = entry ? evaluateSessionFreshness({'
PATCH_J_APPLIED='isSystemEvent'

PATCH_J_FILES=$(grep -rl 'async function initSessionState' dist/*.js 2>/dev/null || true)

if [ -n "$PATCH_J_FILES" ]; then
    for FILE in $PATCH_J_FILES; do
        FILENAME=$(basename "$FILE")
        echo -n "  处理 $FILENAME (Patch J) ... "

        if grep -q "$PATCH_J_APPLIED" "$FILE" 2>/dev/null; then
            echo -e "[J:已存在] ${YELLOW}(跳过)${NC}"
        elif grep -q 'const freshEntry = entry ? evaluateSessionFreshness' "$FILE" 2>/dev/null; then
            # 创建备份
            if [ ! -f "${FILE}.bak.pre-patch-j" ]; then
                cp "$FILE" "${FILE}.bak.pre-patch-j"
            fi

            # 使用 sed 替换：在 evaluateSessionFreshness 前插入 isSystemEvent 检查
            sed -i.tmp 's/const freshEntry = entry ? evaluateSessionFreshness({/\/\/ 补丁 J: 防止心跳\/cron 事件触发 session reset（cherry-pick from v4.1 6c3eea3ce9）\
\tconst isSystemEvent = ctx.Provider === "heartbeat" || ctx.Provider === "cron-event" || ctx.Provider === "exec-event";\
\tconst freshEntry = entry ? (isSystemEvent ? true : evaluateSessionFreshness({/' "$FILE"
            # 同时修改闭合：}).fresh : false → }).fresh) : false
            sed -i.tmp 's/}).fresh : false;/}).fresh) : false;/' "$FILE"
            rm -f "${FILE}.tmp"

            if grep -q "$PATCH_J_APPLIED" "$FILE" 2>/dev/null; then
                PATCHED_COUNT=$((PATCHED_COUNT + 1))
                echo -e "[J:已应用] ${GREEN}✓${NC}"
            else
                echo -e "[J:失败] ${RED}✗${NC}"
                FAILED_COUNT=$((FAILED_COUNT + 1))
            fi
        else
            echo -e "[J:未找到目标] ${YELLOW}(跳过)${NC}"
        fi
    done
else
    echo "  未找到 initSessionState 函数（文件布局可能已变）"
fi

# ============================================================
# 补丁 I 独立目标文件（v3.28+ 拆分了 memory manager 到独立 chunk）
# ============================================================

echo ""
echo -e "${YELLOW}[4/6] 检查 Patch I 独立目标文件（v3.28+ 拆分文件布局）...${NC}"

PATCH_I_STANDALONE=$(grep -rl 'path\.join(this\.workspaceDir, "memory", "\*\*", "\*\.md")' dist/*.js 2>/dev/null || true)

if [ -n "$PATCH_I_STANDALONE" ]; then
    for FILE in $PATCH_I_STANDALONE; do
        FILENAME=$(basename "$FILE")
        echo -n "  处理 $FILENAME (Patch I 独立目标) ... "

        # 创建备份
        if [ ! -f "${FILE}.bak.pre-patch-i" ]; then
            cp "$FILE" "${FILE}.bak.pre-patch-i"
        fi

        CHANGES=0

        # 修复 1: memory glob 路径
        if grep -q 'path\.join(this\.workspaceDir, "memory", "\*\*", "\*\.md")' "$FILE" 2>/dev/null; then
            sed -i.tmp 's/path\.join(this\.workspaceDir, "memory", "\*\*", "\*\.md")/path.join(this.workspaceDir, "memory")/g' "$FILE"
            rm -f "${FILE}.tmp"
            CHANGES=$((CHANGES + 1))
            echo -n "[I-1:已应用] "
        fi

        # 修复 2: extraPaths glob 路径
        if grep -q 'watchPaths\.add(path\.join(entry, "\*\*", "\*\.md"))' "$FILE" 2>/dev/null; then
            sed -i.tmp 's/watchPaths\.add(path\.join(entry, "\*\*", "\*\.md"))/watchPaths.add(entry)/g' "$FILE"
            rm -f "${FILE}.tmp"
            CHANGES=$((CHANGES + 1))
            echo -n "[I-2:已应用] "
        fi

        # 修复 3: multimodal extraPaths glob 路径
        if grep -q 'watchPaths\.add(path\.join(entry, "\*\*", buildCaseInsensitiveExtensionGlob' "$FILE" 2>/dev/null; then
            sed -i.tmp 's/watchPaths\.add(path\.join(entry, "\*\*", buildCaseInsensitiveExtensionGlob([^)]*)))/watchPaths.add(entry)/g' "$FILE"
            rm -f "${FILE}.tmp"
            CHANGES=$((CHANGES + 1))
            echo -n "[I-3:已应用] "
        fi

        if [ $CHANGES -gt 0 ]; then
            PATCHED_COUNT=$((PATCHED_COUNT + 1))
            echo -e "${GREEN}✓${NC}"
        else
            echo -e "${YELLOW}(跳过)${NC}"
        fi
    done
else
    echo "  无独立 Patch I 目标文件（v3.13-1 布局或已修复）"
fi

# ============================================================
# 补丁 K: 修复 patchToolSchemaForClaudeCompatibility 清空 required[] (GitHub #37645)
# 目标：addClaudeParamAliasesToSchema 中的 splice(idx, 1) → splice(idx, 1, alias)
# ============================================================

echo ""
echo -e "${YELLOW}[5/6] 正在应用补丁 K（工具 required 参数修复）...${NC}"

# 补丁 K 特征：splice(idx, 1) 在 addClaudeParamAliasesToSchema 附近
# 已打补丁后的特征：splice(idx, 1, alias)
PATCH_K_SEARCH='params.required.splice(idx, 1);'
PATCH_K_APPLIED='params.required.splice(idx, 1, alias);'

PATCH_K_FILES=$(grep -rl 'function addClaudeParamAliasesToSchema' dist/*.js 2>/dev/null || true)

if [ -n "$PATCH_K_FILES" ]; then
    for FILE in $PATCH_K_FILES; do
        FILENAME=$(basename "$FILE")
        echo -n "  处理 $FILENAME (Patch K) ... "

        if grep -q "$PATCH_K_APPLIED" "$FILE" 2>/dev/null; then
            echo -e "[K:已存在] ${YELLOW}(跳过)${NC}"
        elif grep -q "$PATCH_K_SEARCH" "$FILE" 2>/dev/null; then
            # 创建备份
            if [ ! -f "${FILE}.bak.pre-patch-k" ]; then
                cp "$FILE" "${FILE}.bak.pre-patch-k"
            fi

            # 修复：splice(idx, 1) → splice(idx, 1, alias)，让 alias 取代 original 成为 required
            sed -i.tmp 's/params\.required\.splice(idx, 1);/params.required.splice(idx, 1, alias);/' "$FILE"
            rm -f "${FILE}.tmp"

            if grep -q "$PATCH_K_APPLIED" "$FILE" 2>/dev/null; then
                PATCHED_COUNT=$((PATCHED_COUNT + 1))
                echo -e "[K:已应用] ${GREEN}✓${NC}"
            else
                echo -e "[K:失败] ${RED}✗${NC}"
                FAILED_COUNT=$((FAILED_COUNT + 1))
            fi
        else
            echo -e "[K:未找到目标] ${YELLOW}(跳过)${NC}"
        fi
    done
else
    echo "  未找到 addClaudeParamAliasesToSchema 函数（文件布局可能已变）"
fi

# ============================================================
# 补丁 L: Kimi 流式解析修复 (backport PR #54491)
# 目标：tryParseMalformedToolCallArguments 中 JSON.parse 成功后返回 undefined
# 修复：合法 JSON 返回 { args: parsed, trailingSuffix: "" } 而非 undefined
# ============================================================

echo ""
echo -e "${YELLOW}[6/6] 正在应用补丁 L（Kimi 流式解析修复）...${NC}"

# 补丁 L 特征：JSON.parse(raw); return; （合法 JSON 直接 return 不带值）
# 已打补丁后的特征：const parsed = JSON.parse(raw);
PATCH_L_SEARCH='JSON.parse(raw);'
PATCH_L_APPLIED='const parsed = JSON.parse(raw);'

# 补丁 L 和补丁 K 在同一个文件中（auth-profiles-*.js）
PATCH_L_FILES=$(grep -rl 'function tryParseMalformedToolCallArguments' dist/*.js 2>/dev/null || true)

if [ -n "$PATCH_L_FILES" ]; then
    for FILE in $PATCH_L_FILES; do
        FILENAME=$(basename "$FILE")
        echo -n "  处理 $FILENAME (Patch L) ... "

        if grep -q "$PATCH_L_APPLIED" "$FILE" 2>/dev/null; then
            echo -e "[L:已存在] ${YELLOW}(跳过)${NC}"
        elif grep -q 'JSON\.parse(raw);' "$FILE" 2>/dev/null; then
            # 创建备份
            if [ ! -f "${FILE}.bak.pre-patch-l" ]; then
                cp "$FILE" "${FILE}.bak.pre-patch-l"
            fi

            # 修复：合法 JSON 解析成功后返回解析结果，而非 undefined
            # 原始代码（两行）：
            #   JSON.parse(raw);
            #   return;
            # 替换为（两行）：
            #   const parsed = JSON.parse(raw);
            #   return parsed && typeof parsed === "object" && !Array.isArray(parsed) ? { args: parsed, trailingSuffix: "" } : void 0;
            sed -i.tmp 's/JSON\.parse(raw);/const parsed = JSON.parse(raw);/' "$FILE"
            # 注意：只替换紧跟在 JSON.parse(raw) 后面的 return;（在 try 块内）
            # 使用 perl 做精确替换：匹配 "const parsed = JSON.parse(raw);\n\t\treturn;" 模式
            perl -i -0pe 's/const parsed = JSON\.parse\(raw\);\n\t\treturn;/const parsed = JSON.parse(raw);\n\t\treturn parsed \&\& typeof parsed === "object" \&\& !Array.isArray(parsed) ? { args: parsed, trailingSuffix: "" } : void 0;/' "$FILE"
            rm -f "${FILE}.tmp"

            if grep -q 'trailingSuffix: ""' "$FILE" 2>/dev/null; then
                PATCHED_COUNT=$((PATCHED_COUNT + 1))
                echo -e "[L:已应用] ${GREEN}✓${NC}"
            else
                echo -e "[L:失败] ${RED}✗${NC}"
                FAILED_COUNT=$((FAILED_COUNT + 1))
            fi
        else
            echo -e "[L:未找到目标] ${YELLOW}(跳过)${NC}"
        fi
    done
else
    echo "  未找到 tryParseMalformedToolCallArguments 函数（文件布局可能已变）"
fi

echo ""
echo "============================================================"
echo -e "最终结果："
echo -e "  ${GREEN}已补丁: $PATCHED_COUNT 个文件${NC}"
if [ $FAILED_COUNT -gt 0 ]; then
    echo -e "  ${RED}失败: $FAILED_COUNT 个文件${NC}"
fi
echo "============================================================"
echo ""
echo "提示：如需还原补丁，可用 .bak.pre-patch-bi / .bak.pre-patch-i / .bak.pre-patch-k / .bak.pre-patch-l 备份文件"
echo "  示例: for f in dist/*.bak.pre-patch-bi dist/*.bak.pre-patch-i; do [ -f \"\$f\" ] && cp \"\$f\" \"\${f%.bak.*}\"; done"
