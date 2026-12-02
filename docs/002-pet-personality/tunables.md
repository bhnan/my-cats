# 第二阶段暂定参数

这是 8787dac 的现有默认值清单，不代表用户手感已经验收。L 为对应角色身长，H 为坐高；画面用屏幕点，物理用米和秒（100 点 = 1 米）。第一版通用参数及用户设置见 `../001-desktop-pet-mvp/tunables.md`；若与本文件冲突，第二阶段以代码和本文件为准。

## 怎么调整

- `Resources/config/*.json`：修改资源后重建、签名并重启；不要直接修改已签名 App 内的文件。
- 角色性格：`Resources/personality-examples/{xiashu,xiaodongxi}.personality.json`是素材示例；实际以编译后的角色包 `character.json` 为准。调整源素材的 `personality.json` 后重新编译、导入，不改引擎。
- 下表标“源码常量”的不是设置项；修改后要重建并重新做物理或行为回归。带单位的比值都只在适用范围内解释，不等同于实际测得的用户手感。

## 性格与行为

| 位置 | 当前默认 | 怎么调 |
| --- | --- | --- |
| `Resources/personality-examples/` 的两个 JSON：`drives.energy` | 夏树初值 0.8、休息消耗 0.012/分、走 0.03/分、睡回升 0.05/分；小东西分别 0.6、0.01/分、0.03/分、0.04/分；`awakeFallPerMin` 小东西 0.0135/分、夏树 0.0105/分（走跑等额外消耗仍叠加） | 修改角色素材的对应字段，重编角色包。 |
| 同上：`foodGait`、`smellRadiusBodies`、`batTreatChance` | 夏树 walk、6 L、0.3；小东西 run、screen、0 | 修改角色性格；相遇时认领按距离除以相应步态速度，并非保证某只总赢。 |
| 同上：`zoomies.intervalMin`、`durationSec` | 夏树 20–40 分钟、10–30 秒 | 修改夏树性格；⚡ 触发后同样重新计时。 |
| 同上：`holdToleranceSec`、`heldEffect`、`petApproachMaxSpeed` | 夏树 4–8 秒、无特效；小东西 0、hearts、800 点/秒 | 修改对应性格；`heldEffect` 仅识别 `hearts`、`zzz`。 |
| `Resources/config/needs-default.json`：`aloneDistanceBodies` | 4 L | 修改配置重建。最近同伴在范围内且没互动时 social 不涨不降。 |
| `Resources/config/food.json` | 默认吃 3 秒，夏树 3、小东西 2；站位偏移 0.3 L；拨动滑行 0.25 秒 | 修改配置重建。 |
| `Resources/config/handling.json` | 摆动系数 0.02、弹簧 20、阻尼 9 | 修改配置重建；核对手感和释放。 |
| `Resources/config/object-behavior.json` | 文件夹行为检查 90 秒 | 修改配置重建；不改变 Finder 查询周期。 |

## 玩具选择

`Resources/config/toy-interaction.json`：注意 3 L、出手高度容差 0.15 H、站位容差 0.15 L、爪半径 0.15 L、最小站位间距 0.8 L、等候 1.25 L。追逐每 0.25 秒重算，离开注意范围 3 秒或连续 20 秒未进入 0.5 L 放弃；机会出手距离 0.3 L、每 0.5 秒尝试、概率 0.5，出手冷却 1 秒。各方向初始速度变化：forward 4、ground 2、up 3、catch 2.5 m/s，对应角度 +15°、−30°、+45°、+90°。这些是配置值；羽毛的命中仍由屏幕坐标扫掠决定，且羽毛冲量另受上限约束。

## 地面球和悬挂绳

| 位置 | 当前值 | 修改方法 |
| --- | --- | --- |
| `Sources/Physics/GroundBallWorld.swift` | 地面 Box2D 重力为 0、线阻尼 1.8；球高度低于 0.3 H 时与猫地面碰撞体接触 | 源码常量；调整后重跑八方向、弹跳、碰撞和爪点测试。 |
| `Sources/Physics/PhysicsWorld.swift` | 绳 12 节；60 Hz 物理步、每步 16 子步；杆头速度上限 3000 点/秒、加速度上限 30000 点/秒² | 源码常量；重跑六种绳子曲线和端到端爪击。 |
| 同上 | 绳段线阻尼 0.1、角阻尼 8；羽毛线阻尼 1.5、角阻尼 8；二次阻力系数绳段 8、羽毛 0.16；羽毛最大速度 15 m/s | 源码常量；力按质量和速度平方计算，单位与物理步一致。 |
| `Resources/config/toy-display.json` | 球半径 32 点、羽毛高度 100 点、杆长 200 点、每节绳长 12 点；羽毛近似半径为图高的 0.25 | 修改配置重建，需同时核对命中和渲染。 |

跑酷、窗口跳跃范围、抓点及素材切段细节见 `spec.md` 和角色包。数值修改后应记录版本，先跑自动测试、离线曲线，再看真实录屏。
