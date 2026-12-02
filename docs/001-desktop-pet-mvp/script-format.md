# 我家的猫剧本格式 v2

剧本放在 `Resources/scripts/` 下，以 `.scripts.json` 结尾，UTF-8。一个文件可以是一个剧本对象，或剧本对象数组；数组里的错误只拒绝出错的那个剧本。`format` 支持 `mycats.scripts/1` 和 `mycats.scripts/2`；v1 按原有规则读取，v2 才可使用下述扩展。加载错误报告文件名和 JSON 字段路径；JSON 本身不合法时报告解析错误。不同文件的 `id` 必须唯一。

## 剧本对象

- `id`：非空字符串。
- `kind`：`autonomous`、`reaction`、`social`、`toy`、`object`。自主、反应、社交、玩具与文件夹物件均参与各自的调度。
- `cast`：演员槽名称到约束的对象；`needs` 是全部必需能力标签，`tags` 是全部必需角色标签，`pairWith` 供多角色扩展。M5 社交匹配两个不同演员槽；`pairWith` 指向另一个槽，要求两者有同一个双宠包。
- `when`：可选；`all` 是必须同时成立的角色状态（`idle`、`moving`、`sleep`、`sitting`），`maxDistanceBodies` 限制角色脚点间欧氏距离，单位为两只角色身长的平均值；`actors` 可选，键是演员槽名，值是该演员必须同时满足的状态数组，须与 `all` 同时满足；`notActors` 可选，按演员槽指定不得存在的状态；`pairEntry` 可选，指定两个演员须已位于该双宠能力的入口站位。未知槽名在加载时按字段路径报错。
- `score`：正的 `weight`、`novelty`、`distance` 倍数和非负的 `cooldownMin`。新鲜度按上次开始时间增长；乘角色 `personality` 中以剧本 id 为键的倍数，以及 0.9–1.1 的随机值。未演过的活动有较高的新鲜度。
- `steps`：非空步骤数组；`onCancel` 是可选收场步骤数组，省略时回休息姿势。

每步恰好有一个动作键；可附 `actor`（演员槽）、`timeoutSec`（正数，默认 60）、`probability`（0–1，默认 1）。超时或失败进入 `onCancel`，收场自身超时也会结束；不执行后续普通步骤。`play` 可用 `durationMin`/`durationMax`（秒）随机取时长；`durationSec` 是固定秒数；`count` 为次数；`wait: "timer"` 也可用 `durationMin`/`durationMax` 随机等待。`joint` 的 `skipIfPairMissing: true` 只在对应双宠包缺失时跳过，不能掩盖站位或解码失败。社交 `goto` 的 `distanceBodies` 是两只脚点间距，单位为两只角色的平均身长；内置打招呼暂定 1.0，可只改剧本调整。

| 动作键 | 值 | 行为 |
| --- | --- | --- |
| `goto` | `relocate`、社交目标 `greeting:槽` / `away:槽` / `jointStart:槽` / `sleepNext:槽`，物件目标 `object`，或屏幕点 `{"x": 500, "y": 300}` | 在活动区内按目标规则挑选有目的的落脚点；按边缘、其他猫和前台窗口重叠打分。`object` 仅用于物件剧本，由导演提供已预约站位。 |
| `pose` | `rest`、`move`、`sleep` | 通过动作图抵达姿势。 |
| `face` | `left`、`right`、`actor:槽`、`jointFacing:槽` 或物件剧本的 `object` | 先回休息姿势，再做四帧转身。 |
| `play` | 能力标签 | 按 `count`、时长或 `until: "petEnd"` 播放。 |
| `wait` | `timer`、`petEnd` 或角色状态 | 等待 `durationSec`、抚摸结束或指定状态。 |
| `effect` | `hearts`、`zzz` | 爱心和睡眠效果；实际显示期由抚摸与睡眠状态控制。 |
| `parallel` | 步骤数组 | 同时启动各分支，全部结束后继续。 |
| `repeat` | 步骤数组 | 以 `count` 或 `durationSec` 为终止条件反复执行。 |
| `sync` | 演员槽名称数组 | 等待指定演员槽均到达；`parallel` 各分支可指定自己的 `actor`。 |
| `joint` | 双宠能力 | M5 切换到双宠画面；可用 `probability` 决定执行概率。 |
| `chase`、`strike` | 字符串 | M6 玩具剧本使用的目标标识，如 `ball` 或 `lure`；其他类型剧本仍不启用。 |

一只猫同时只预约一个剧本。点击、抚摸反应抢占自主活动并执行其 `onCancel`。睡着的猫被摸时保留睡眠画面，只显示爱心。`relocate` 每次开始后按活跃度安排下一次：低 5–10 分钟、中 3–6 分钟、高 1–3 分钟；反应优先，换地方到期后在下一可用自主时隙执行。

## M5 社交预约约定

双宠 `joint` 动作播放期间不可抢占，等待步骤仍可抢占；全部暂停或退出不需要先播放 out。

导演对候选调用 Body 的到达估算，将准备时间计入距离系数；惩罚有界，未演过的互动仍保留较高新鲜度。每次社交接近目标的 `goto` 及其并行容器的超时由本次演员估算决定：较慢的一只的估算秒数 × 1.5 + 5，上限 90 秒；磁盘上的剧本不被改写。取消日志记录原因、演员、步骤、估算和实际耗时。

导演每 2–4 分钟尝试一次社交。这里的“空闲”包括未预约剧本，以及只在自主活动（含换地方）中的角色；反应、社交、玩具、物件不可由社交抢占。站位使用当前实际位置。社交必须原子预约双方，不能只抢到一方。接管自主活动时先按各动作安全切换点执行 `onCancel`；如果新剧本要求某演员为 `sleep`，则跳过该演员的 `onCancel`，保留其睡姿直接交给新剧本。

并排睡的前提例子（`a` 必须在睡，`b` 必须尚未睡着）：

```json
"cast": { "a": { "needs": ["sleep"] }, "b": { "needs": ["sleep"] } },
"when": { "all": [], "actors": { "a": ["sleep"] }, "notActors": { "b": ["sleep"] } }
```

## 例子

```json
{
  "format": "mycats.scripts/1",
  "id": "idle",
  "kind": "autonomous",
  "cast": { "cat": { "needs": ["idle"] } },
  "when": { "all": [] },
  "score": { "weight": 1, "cooldownMin": 0, "novelty": 1.5, "distance": 1 },
  "steps": [
    { "actor": "cat", "play": "idle", "durationMin": 20, "durationMax": 60, "timeoutSec": 65 },
    { "actor": "cat", "play": "selfcare", "count": 1, "probability": 0.2, "timeoutSec": 30 }
  ],
  "onCancel": [ { "pose": "rest", "timeoutSec": 30 } ]
}
```

## 玩具动作暂定配置（M6）

`Resources/config/toy-interaction.json` 使用 `mycats.toy-interaction/1`，供运行时加载；数值为可调暂定值。注意范围为 3 个身长，出手圆半径为 0.15 个身长。对每个候选出手动作，在出手期的爪点中计算相对脚点的最低和最高位置，上下各放宽 0.15 个坐高；玩具中心高度落入范围的动作才是候选。取出手期内离脚点最远的爪点，按姿势镜像轴、当前朝向和显示比例算水平偏移 dx；理想脚点 x = 玩具中心 x − dx。选当前脚点离理想脚点水平距离 d 最小的候选。根据预判或下文的机会出手条件决定是否出手；尚不满足时继续接近并重新评估。玩具位于脚点下方且没有高度候选时，先按路线规则走到玩具底部高度，再重新评估；玩具过高则等待。到位后按所选镜像朝向转身，再做预判。

首次真实接触时每次出手只施加一次冲量，大小为玩具质量乘以配置的 Δv：forward 4 m/s、朝向前方上 15°；ground 2 m/s、前方下 30°；up 3 m/s、前方上 45°；catch 2.5 m/s、向上。预判只决定何时出手，不能代替物理接触。

玩具显示及调度的额外暂定值在 `Resources/config/toy-display.json`：球半径 32 点、挂件画布高 100 点、杆长 200 点、杆仰角 30°、绳每节 12 点；静止玩具兴趣间隔 25 秒，运动玩具 3 秒，速度阈值 12 点/秒。接近目标时按候选动作的爪点求理想脚点；预测尚未命中时继续等待并重新评估。追球时朝地面走，追空中挂件时保持脚点高度。夹球救援阈值 3 秒、低于 5 点/秒，向上 Δv 0.3 m/s；实际接触结束后才会重新计时。挂件目标中心和近似半径分别取画布显示高的 0.45 和 0.25；这些数均供 M6 真机调整，不改变包格式。 两只猫各自预约目标脚点，按较大身长的 0.8 倍排除别猫实际脚点及预约点；两侧不可用时退到玩具旁 1.25 个身长等待，若活动区和间距约束使等待点不可用则原地等待。侧身 bat/pounce 面向玩具；正面 swat/jump_catch 分别使用真实爪点计算不镜像和镜像站位，不强制面朝玩具。等待和最小间距配置在 toy-interaction.json。

### 移动玩具追逐与机会出手（v3.21）

`toy-interaction.json` 的 `chaseReplanSeconds`、`chaseLostSeconds`、`chaseNoNearSeconds`、`chaseNearBodies` 分别暂定 0.25 秒、3 秒、20 秒、0.5 身长。追逐使用单调时钟、持续按目标当前位置重新规划；超出 3 身长注意范围超过 3 秒，或连续 20 秒没有进入 0.5 身长，才结束追逐。通用剧本步骤与重复容器的固定超时不适用于玩具 chase / strike。路径改向仍等待步态安全切换点。

`opportunityDistanceBodies`、`opportunityIntervalSeconds`、`opportunityProbability`、`strikeCooldownSeconds` 分别为 0.3 身长、0.5 秒、0.5、1 秒。可预判命中时优先出手；否则只对高度合格、理想脚点距离不超过 0.3 身长的候选每 0.5 秒做一次机会尝试，允许扑空。安全收尾和转身完成后播放所选动作；上次出手结束后至少等待 1 秒。命中和冲量仍以物理接触为准。

## v2 条件、移动与新步骤

- `when` 里的 `drive.energy`、`drive.play`、`drive.hunger`、`drive.social`、`drive.fear` 各接受 `{ "op": "lt|lte|eq|gte|gt", "value": 0–1 }`；有多个条件时须全部满足，双演员时每个演员都须满足。`state` 可为 `sleeping`、`sitting`、`held`、`moving`、`idle`；`trigger: "encounter"` 仅由相遇导演触发。它们与 v1 的条件同时满足。
- `goto` 可带 `gait: "walk|run|sprint|stalk"`，按角色能力标签选实际步态，缺失时步骤失败，不静默改走路。目标支持 `cursor`；`treat`、`hideSpot`、`platform` 在格式中预留，等 N4/N5 接线，当前包含这些目标的剧本加载给警告、不参与匹配。
- `attend` 的值可为 `left`、`right`、`cursor` 或场景中的角色 id：先转向目标；角色有 `attend` 能力时再播放该动作，没有则只转向。缺目标时步骤失败。自动注意事件使用独立的每角色 8 秒冷却。
- `consume: "treat"` 吃掉当前演员已认领的冻干：执行 `eat.in`、`eat.loop`、`eat.out`，吃的时长取角色配置或可选 `durationSec`；`goto: "treat"` 到该冻干位置。没有认领时不匹配，运行期间失去认领则步骤失败；多演员剧本中应通过 actor 指定已认领冻干的演员。`route`、`flee` 为 N5 预留，加载警告且不参与匹配。
- `nearby` 随机散步已移除；旧剧本含此目标时加载警告且不参与匹配。`relocate` 只从可见文件夹的上方或旁边、想找同伴不低于 0.6 时的同伴附近、以及不与前台窗口重叠的位置选。无候选时该步骤失败并记录原因。主动找同伴、注意、找地方休息分别记录移动目的 `companion`、`attend`、`rest`；其他目的见 002 spec §5.2。
- v2 性格没有 `drives` 或只填部分字段时，用 `Resources/config/needs-default.json` 逐字段补全；有显式值时以素材为准。文件中的需要速率和初值是暂定值，单位见字段名；`aloneDistanceBodies` 默认 4，最近同伴在 4 个自身身长以外才算独处，同伴在范围内且没有互动时 social 不涨不降。旧 v1 包也使用这份默认值。

示例：
```json
{"format":"mycats.scripts/2","id":"look-around","kind":"autonomous","cast":{"cat":{}},"when":{"state":"sitting","drive.play":{"op":"gte","value":0.6}},"score":{"weight":1},"steps":[{"attend":"cursor"},{"goto":"cursor","gait":"walk"}]}
```

## 用户自定义相遇剧本

将文件放入用户 scripts 目录，或通过导入界面导入。使用 v2、两个演员槽，以及 `when.trigger: "encounter"`。相遇时满足 cast、when 和可执行条件的剧本与内置组合一起抽取；`score.weight` 乘两位演员按剧本 kind 计算的平均需要系数、该角色对该剧本的新鲜度，以及 0.9–1.1 的随机扰动。相遇不套用自主选择的 0.15 门槛。新鲜度按角色对和剧本 id 单独记录：从未完成时为 3；完成后为 `1 + min(经过分钟 / 20, 2)`。`score.novelty` 和 `score.distance` 不参与相遇表权重。完成后才重置新鲜度；剧本被取消不重置。可按演员槽约束能力、状态或相对目标；所有条件必须同时满足。

```json
{
  "format": "mycats.scripts/2",
  "id": "user_encounter_hello",
  "kind": "social",
  "cast": {"a": {}, "b": {}},
  "when": {"trigger": "encounter"},
  "score": {"weight": 1},
  "steps": [
    {"actor": "a", "face": "actor:b"},
    {"actor": "b", "face": "actor:a"},
    {"actor": "a", "wait": "timer", "durationSec": 1}
  ]
}
```

## 文件夹物件（M7）

`goto: "object"` 和 `face: "object"` 只用于 `kind: "object"`：目的地及朝向来自导演预约的文件夹位置。顶边、左边、右边是同一文件夹的三个共享位置；任一位置同一时间只预约给一只猫，perch 与 nap 共用顶边。文件夹被遮挡、移走或删除时取消剧本，执行收场并走开。导演按权重、新鲜度、距离及前台窗口遮挡评分；`Resources/config/object-behavior.json` 中 `checkIntervalSeconds` 暂定 90 秒，权重和冷却见三个文件夹剧本。目录条目标识仅由位置生成，不读取名称或路径；两轮查询间文件夹互换位置无法区分。
