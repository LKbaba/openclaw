# OpenClaw 本地补丁

本目录包含 OpenClaw 的本地适配补丁，用于解决中国网络环境和特定 bug。

## 补丁列表

### dist/ 补丁（`apply-dist-patches.sh`）

| 补丁 | 说明 | 原因 |
|------|------|------|
| **B** | memory embedding 代理注入 `proxy: "env"` | 中国网络环境需要代理访问 OpenRouter embedding API |
| **I** | chokidar v5 glob 路径兼容修复 | chokidar v5 不支持 glob 路径，导致 `memory/` 子目录文件无法被 watch |

### dingtalk 扩展补丁（在 `~/.openclaw` 仓库中）

| 补丁 | 说明 |
|------|------|
| **C** | emoji 修复 `fixDingtalkEmoji()` 零宽空格注入 |
| **D** | cherry-pick 升级（文档服务、引用文件解析、颜文字分类等） |
| **E** | connection-manager.ts 连接稳定性修复 |
| **F** | Dashboard 显示修复 |

## 使用方法

```bash
# 在 pnpm install 或 pnpm build 之后运行
cd openclaw
bash patches/apply-dist-patches.sh
```

## 何时需要重新应用

- `pnpm install` 后
- `pnpm build` 后
- 升级 OpenClaw 版本后（需检查脚本是否仍然兼容）

## 升级到新版本的流程

1. `git fetch upstream` 拉取新 tag
2. 创建新分支 `loki/vX.Y.Z` 基于新 tag
3. Cherry-pick 本补丁 commit
4. 运行 `bash patches/apply-dist-patches.sh`
5. 如果脚本报错，检查 dist 文件是否有变化，更新脚本
6. 测试通过后更新主项目子模块指针
