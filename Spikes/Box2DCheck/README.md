# Box2D 工具链验证

- 上游：<https://github.com/erincatto/box2d>，正式版 `v3.2.0`。
- 标签对应提交：`178495ba35695aefe9c321e569d2277f06db3b90`。
- 获取的上游 tarball SHA-256：`98da9cbf14c1032dd9d93f7000b10abc054904192e0656d9616f65bd62b417dc`。
- 只保留上游 `src/`、`include/`、`LICENSE`；MIT 原始许可证位于 `Vendor/box2d/LICENSE`。
- 执行：在本目录运行 `swift run -c release`。程序验证回弹和最终静止，并在失败时以非零码退出。
