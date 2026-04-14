# OpenClaw 本地补丁

本目录包含 OpenClaw 的本地适配补丁，用于解决中国网络环境和特定 bug。

## 当前版本：v4.14（2026-04-14 升级）

### 当前维护的补丁（共 1 个）

| 补丁 | 说明 | 原因 |
|------|------|------|
| **B** | memory embedding 代理注入 `proxy: "env"` | 中国网络环境需要代理访问 OpenRouter embedding API（Gemini Embedding） |

### 历史补丁（v4.14 中已原生修复，不再维护）

| 补丁 | 修复内容 | 修复版本 | 依据 |
|------|---------|---------|------|
| **I** | chokidar v5 glob 路径兼容修复 | v4.14 | v4.14 `manager-*.js` 直接使用 `path.join(dir, "memory")` 不再用 glob |
| **J** | session reset 修复 | v4.14 | PR #66073 "Gateway/sessions: preserve shared session route on system events" |
| **K** | 工具 required 参数修复 | v4.14 | v4.14 `auth-profiles-*.js` 中 `splice(idx,1,alias)` 已正确实现 |
| **L** | Kimi 流式解析修复 | v4.14 | PR #54491 "fix(kimi): preserve valid Anthropic-compatible toolCall arguments" |
| **C/D/E/F** | DingTalk 插件适配 | v3.5.2 | 已被 @soimy/dingtalk v3.5.2 插件覆盖 |
| **A** | kimi-coding native 模式 | v3.13-1 | v3.13-1+ 默认 `anthropicToolSchemaMode:"native"` |
| **G** | 心跳定时器保活 | v3.13-1 | v3.13-1+ gateway-cli 内置重试 |

## 使用方法

```bash
# 在切换到新版 dist/ 后运行
cd openclaw
bash patches/apply-dist-patches.sh
```

## 何时需要重新应用

- `pnpm install` 或 `pnpm build` 后（会覆盖 dist 文件）
- 升级 OpenClaw 版本后（需先验证补丁特征字符串是否仍然有效）

## 升级到新版本的流程

1. `git fetch upstream --tags` 拉取最新 tag
2. 创建新分支 `git checkout -b loki/vX.Y.Z vX.Y.Z-tag`
3. Cherry-pick 本 patches 目录的提交（或手动复制）
4. **先用 grep 验证补丁特征字符串是否仍然存在**（文件名含 hash 可能变化）
5. 如果特征字符串变化，更新 `apply-dist-patches.sh` 中的搜索模式
6. 运行 `bash patches/apply-dist-patches.sh`
7. 用 `grep` 验证补丁已成功应用
8. 测试通过后更新主项目子模块指针

## 版本升级记录

| 版本 | 补丁数量 | 变化 |
|------|---------|------|
| v3.13-1 | 2 (B/I) | 初始化补丁脚本 |
| v3.28 | 5 (B/I/J/K/L) | 新增 J/K/L |
| **v4.14** | **1 (仅 B)** | **I/J/K/L 全部原生修复** |
