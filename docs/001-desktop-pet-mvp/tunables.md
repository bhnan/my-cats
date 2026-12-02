# 暂定参数清单（M5–M8，供 G3 后调整）

截至 2026-11-28。数值为当前仓库默认值，不是用户体验最终结论；L = 当前猫身长、H = 坐高，屏幕点与物理米不同（100 点 = 1 米）。修改前备份，调整后重跑测试并记录版本。

## 怎么改、何时生效

- **用户能直接改**：菜单“设置…”中的大小、活跃度、屏幕、文件夹开关，保存在系统偏好中；大小、活跃度和文件夹开关立即生效，屏幕下次启动生效。显示/隐藏和显示名也按角色保存在偏好中。
- **开发者改资源**：`Resources/config/*.json` 和 `Resources/scripts/*.scripts.json` 会由 `scripts/bundle.sh` 复制到 App 的 `Contents/Resources/`；修改源文件后重新构建、签名并重启 App 才能确保正式包采用新值。不要直接改已签名 App 内文件；该操作会影响签名完整性。命令行开发运行没有 bundle 时才回退到仓库资源。
- **用户剧本**：`~/Library/Application Support/MyCats/scripts/*.scripts.json` 在启动时与内置剧本一起加载，也可通过导入界面导入；更改后重新导入或重启。格式见 `script-format.md`，避免与内置剧本 ID 冲突。
- **玩具物理**：动态参数实际存于导入产物 `~/Library/Application Support/MyCats/toys/*.toy/toy.json`；模板默认值由 `Sources/PetPackKit/ToyCompiler.swift` 编译时写入。调整包前备份并重新验证、重启；重新编译可能覆盖手改，长期修改应改编译输入/默认实现而不是只改产物。杆是运动学刚体，不填动态物理参数。
- 表中标注 **源码常量** 的不是设置界面或 JSON 项，不能声称改配置即可生效；改源码需重新构建及回归测试。

## M6 玩具追逐与出手

配置：`Resources/config/toy-interaction.json`，键与单位如下。

| 键 | 默认 | 含义 |
| --- | ---: | --- |
| `attentionBodies` | 3 L | 注意范围 |
| `heightToleranceSittingHeights` | 0.15 H | 爪点高度范围上下容差 |
| `positionToleranceBodies` | 0.15 L | 理想脚点到位容差 |
| `turnDeadZoneBodies` | 0.3 L | 转身判断死区 |
| `pawRadiusBodies` | 0.15 L | 爪点碰撞圆半径 |
| `minimumSeparationBodies` | 0.8 L | 站位最小间距，以较大角色身长计 |
| `waitingDistanceBodies` | 1.25 L | 两侧不可用时的等待距离 |
| `chaseReplanSeconds` | 0.25 秒 | 按固定时间轴重规划 |
| `chaseLostSeconds` | 3 秒 | 离开注意范围持续多久放弃 |
| `chaseNoNearSeconds` | 20 秒 | 连续未接近多久放弃 |
| `chaseNearBodies` | 0.5 L | 上项“接近”的距离 |
| `opportunityDistanceBodies` | 0.3 L | 机会出手站位距离 |
| `opportunityIntervalSeconds` | 0.5 秒 | 机会出手尝试周期 |
| `opportunityProbability` | 0.5 | 每次尝试概率 |
| `strikeCooldownSeconds` | 1 秒 | 两次出手最小间隔 |

`impacts` 的 `deltaV`（m/s）和 `angleDegrees`：`forward` 4 / +15°，`ground` 2 / −30°，`up` 3 / +45°，`catch` 2.5 / +90°；实际冲量 = 质量 × Δv，同一次出手仅首次真实接触施加。具体出手选择按角色爪点数据，不再用固定高度距离表（见 `script-format.md`）。

## M6 玩具显示与调度

配置：`Resources/config/toy-display.json`。

| 键 | 默认值 | 含义 |
| --- | ---: | --- |
| `ballRadiusPoints` / `ballSpawnFraction` | 32 点 / 0.36 | 球显示半径 / 放出时横向位置比例 |
| `lureHeightPoints` / `wandLengthPoints` / `wandAngleDegrees` | 100 点 / 200 点 / 30° | 羽毛、杆的显示大小和角度 |
| `ropeSegmentLengthPoints` | 12 点 | 每节绳长 |
| `lureCenterFraction` / `lureRadiusFraction` | 0.45 / 0.25 | 羽毛目标中心和近似半径相对显示高的比例 |
| `idleInterestSeconds` / `activeInterestSeconds` | 25 秒 / 3 秒 | 静止 / 运动玩具兴趣检查间隔 |
| `movingThresholdPointsPerSecond` | 12 点/秒 | 运动判定速度 |
| `squeezeSeconds` / `squeezeSpeedPointsPerSecond` / `squeezeDeltaVMetresPerSecond` | 3 秒 / 5 点/秒 / 0.3 m/s | 夹球救援时长、低速阈值和向上速度增量 |

玩具模板物理默认值（`ToyCompiler.swift` → 各 `toy.json`，见 `pack-format.md`）：球密度 1.0 kg/m²、弹性 0.45、摩擦 0.6、线阻尼 0.1、角阻尼 0.3、滚动阻力 0.02；挂件密度 0.3 kg/m²、弹性 0.1、摩擦 0.4、线阻尼 2.0、角阻尼 3.0。绳子 12 节，每节密度 0.1 kg/m²、线阻尼 0.5、角阻尼 1.0，是 `Sources/Physics/PhysicsWorld.swift` 中的源码常量；关节上限和物理稳定性改动须回归验证。

## M5 社交和 M7 文件夹

| 位置 | 默认 | 怎么调 |
| --- | --- | --- |
| `Resources/scripts/greeting.scripts.json` → `steps` 的 `distanceBodies` | 1.0 平均 L | 修改剧本对应字段，重打包或以新 ID 导入用户剧本；观察鼻尖是否接近而不重叠。 |
| `Resources/scripts/sleep_next.scripts.json` → `joint.probability` | 0.7 | 同上；控制并排睡后接抱睡的概率。两段 `wait` 各 5–10 秒。 |
| 五类社交剧本的 `score` | `weight=1`、`cooldownMin=2`、`novelty=1.5`、`distance=1` | 修改各自剧本的 `score`；只影响匹配/打分，不保证指定时间出现。 |
| `Sources/Mind/SocialDirector.swift` | 120–240 秒检查一次 | **源码常量**；要修改检查周期需改代码和重建。 |
| `Sources/Mind/ScriptEngine.swift` | 低 300–600 秒、中 180–360 秒、高 60–180 秒 | 选择活跃度可切换区间；区间本身是**源码常量**。 |
| `Resources/config/object-behavior.json` → `checkIntervalSeconds` | 90 秒 | 修改文件夹导演的检查周期并重打包；不改变 Finder 轮询周期。 |
| `Resources/scripts/folder_perch.scripts.json`、`folder_beside.scripts.json`、`folder_nap.scripts.json` | 权重 1、冷却 2 分钟；坐 20–35 秒，睡 30–45 秒 | 改对应 `score` 与步骤时间并重打包；资格和可见性仍受世界快照限制。 |
| `Sources/Sense/WorldSensor.swift` | 前台窗口 1 秒、Finder 5 秒 | **源码常量**；轮询及失败策略变化需改代码和测试。 |

## M8 设置默认值

`Sources/Core/AppPreferences.swift` 为首次启动默认：中等（坐高 160 点；小 120、大 200）、低活跃度、主屏、允许文件夹、角色可见且使用包内名称。用户在菜单“设置…”或每只猫子菜单中调整，偏好键为 `mycats.preferences.v1`；开机启动由 SMAppService 单独管理，不以该偏好键冒充系统登录状态。
