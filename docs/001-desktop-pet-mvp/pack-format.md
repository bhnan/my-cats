# MyCats 包格式 v1 与 v2

状态：v1 接口已在 M2 审查通过；v2 扩展随第二阶段 N2 交审。本文定义各模块之间的文件接口，不把聊天记录作为规范的一部分。

## 公约

- 字符编码 UTF-8；JSON 数字为十进制。除明确标为可选的字段之外，字段必填；数组和映射可以为空，另有约束的除外。
- 每种 JSON 的 `format` 是精确的版本标识；读取器拒绝不认识的版本。未知字段忽略并在 validate 中警告，缺少必填字段和类型错误按字段路径报错，例如 `poses[0].foot`。
- 路径相对包根目录，不允许绝对路径、`..` 或通过符号链接跳出包。
- 编译产物里的所有点和多边形均用**各自画布的像素**，原点左上、x 向右、y 向下。Stage 自己换算到屏幕坐标。画布的 `width`、`height` 是像素整数；点是 `{ "x": number, "y": number }`。
- 帧率为 24 fps；帧从 0 开始，范围 `{ "start": n, "end": m }` 为左闭右开 `[n,m)`。段落文件各自从关键帧开始。
- 物理单位为米、千克、秒；1 米 = 100 屏幕点，重力 9.8 m/s² 向下。Physics 负责画布、屏幕点和物理世界之间的换算。

## 共用结构

- `collision`：`{ "kind":"polygon", "points":[点,…] }` 是凸多边形；圆为 `{ "kind":"circle", "center":点, "radius":数字 }`。顶点顺序沿边排列。
- `segments` 每项为 `{ "name":名称, "file":包内路径, "frames":正整数 }`；名称为 `intro`、`loop`、`outro`、`once` 等。顺序决定对应遮罩帧的拼接顺序。
- 帧点为 `{ "frame":帧号, "point":点 }`。

## 自定义角色输入 `character.json`

猫模板无须此文件；其他角色可在素材目录放 `character.json`，其输入格式为 `mycats.character-source/1`，与编译输出的 `mycats.character/1` 不同。必填 `id`、`name`、`tags`、`poses`、`clips`。`poses` 每项含 `name`、`purpose`（`rest` / `move` / `sleep`）、`image`（相对素材目录的 PNG）；`clips` 每项含 `id`、`file`（MP4 或 MOV）、`type`、`fromPose`、`toPose`、`capabilities`。可选 `gaitSpeed`（身长/秒）、`strikeDirection`、`inPlaceJump`；角色顶层可选 `personality`，以剧本 id 为键、非负有限数为权重倍数（例如 `{"sleep":2}`），省略时沿用默认；出手类必须给 `strikeDirection`，非走/跑的自定义步态必须给 `gaitSpeed`。必须包含 `idle` 循环、`move.walk` 步态，所有用到的姿势必须有向互达。输入的未知字段忽略并写入质检警告。猫模板对同名动作支持 `.mp4` 或 `.mov`，两者同时存在时优先 MP4。

`jump` 三阶段（起跳/空中/落地）是未来扩展，当前 M2 无此素材；若输入该类型，编译器明确报未实现，不静默伪装成 `once`。

## 角色包

`<id>.character/character.json` 的 `format` 为 `mycats.character/1`：

- `id`、`name`、`tags`、`canvas`：角色标识、显示名、标签数组和画布尺寸。
- `poses` 数组每项：`name`、`purpose`（`rest` / `move` / `sleep`）、`image`（姿势 PNG 路径）、`foot`（脚点）、`collision`（凸多边形）。姿势图已经在共同画布上完成对齐。
  - `mirrorAxisX` 可选，画布像素坐标，取前景遮罩与其镜像 IoU 最大的竖轴；缺省使用 `foot.x`，保持旧包兼容。运行时使该轴在世界坐标中的位置保持不变。
- `clips` 数组每项：`id`、`type`（`loop` / `once` / `gait` / `jump` / `strike`）、`fromPose`、`toPose`、`capabilities` 字符串数组、`segments`、`transitions`、`interruptible`；可选 `loopRange`、`gaitSpeed`、`strike`、`exitRanges`。
- `exitRanges`：循环段内部的零基帧范围数组，`start` 含、`end` 不含，按顺序排列且不重叠。仅 `type: loop` 使用；编译时逐帧与起始姿势图的二值前景算 IoU，≥ 0.93 的帧纳入范围，空数组表示无可退出帧。缺失表示旧包，validate 报警告，运行时立即切换并做 8 帧淡入淡出；有值时在 12 帧内找下一退出帧，找到做 4 帧淡入淡出，否则立即切换并做 8 帧淡入淡出。步态不使用此字段。格式仍为 v1。
  - `transitions` 每项是 `{ "from":段名或姿势名, "to":段名或姿势名, "crossfadeFrames":非负整数 }`。
  - `loopRange` 是所选原始 24 fps 帧序列的半开区间；播放使用 `loop` 段落文件。`gaitSpeed` 是身长/秒，步态必填。
  - 出手类的 `strike` 为 `{ "activeRanges":[范围,…], "pawPoints":[帧点,…], "direction":字符串 }`；多个不连续出手期用多个范围表示。轨迹的帧号以对应已编译片段帧序列为基准，点是包画布坐标。
- `masks` 数组每项：`clip`、`file`、`format`（`mycats.mask/1`）、`frames`、`width`、`height`。每个动作恰有一个遮罩文件，帧数等于该动作各段落帧数之和。
- `body`：`length` 和 `sittingHeight` 为画布像素，可选 `maxJumpHeights`、`maxJumpLengths`；`personality` 为名称到权重倍数的映射。
- 编译后的视频和姿势图已对齐，角色清单不含拟合参数。拟合参数进入报告。

必须具有 `idle` 循环和 `move.walk` 步态，所有使用到的姿势通过动作有向图互相可达。

## 遮罩二进制 `mycats.mask/1`

小端序：4 字节 ASCII `MCMK`，随后 u16 版本号 1、u16 宽 64、u16 高 64、u32 帧数。此 14 字节文件头之后，每帧 64 行、每行 8 字节，共 512 字节；每字节高位对应较小的 x，1 为前景，0 为背景。原点左上。编译时以源画布像素中心最近邻采样到 64×64，alpha ≥ 128 判为前景。数据长度必须恰好是 `14 + 512 × 帧数`。

## 双宠包

`<idA>+<idB>.pair/pair.json` 的 `format` 为 `mycats.pair/1`，包含 `id`、两个不同角色 ID 组成的 `characters`、`canvas` 和 `clips`。每段 `clips` 项有 `id`、`capabilities`、`segments`、可选 `first` / `last`、`scales` 和 `scaleGroup`；`hubs` 是姿势名到包内 PNG 路径的映射，`masks` 使用角色包相同的逐动作遮罩结构。只有能与单只画面衔接的一端才填对应的站位：例如 D 端不填。

出现时 `first` 和 `last` 各含两个 `{ "character":角色 ID, "foot":点, "pose":姿势名, "facing":"left"|"right"|"front" }`；`scales` 各含两个 `{ "character":角色 ID, "pairToSingle":正数 }`，表示双宠画布尺度到该角色单只画布尺度的倍数。`scaleGroup` 相同的片段共用缩放，供播放时识别连续动作。有入口时 `entryCrossfadeFrames` 必填，有出口时 `exitCrossfadeFrames` 必填：通常 3 帧，若该端两只比例差超过 8% 则为 6 帧；无入口/出口时不填。循环段另填 `loopRange` 和 `loopSeamCrossfadeFrames`。双宠动作播放期间不可抢占，选定循环次数后完整播放至 out；全部暂停或退出不需要先播放 out。

## 玩具包

`<id>.toy/toy.json` 的 `format` 为 `mycats.toy/1`。字段 `id`、`type`（`ball` / `lure` / `stick` / `food`）、`image`、`canvas`。除 food 外，`bodyType`（`dynamic` / `kinematic`）必填；`collision`、`anchors`、`physics` 按类型决定：

- ball：动态圆形，必须有圆心和外接圆半径；不填 `anchors`；填动态 `physics` 和 `rollingResistance`。
- lure：动态凸多边形；`anchors.attachment` 是顶部挂环中心；填动态 `physics`。
- stick：运动学刚体；`anchors.handle` 是握柄点、`anchors.tip` 是杆头挂环；不填动态 `physics`。可不填碰撞体。
- food：不参与物理；`image` 指向抠好的透明 PNG，`canvas` 与图片一致，`displaySizeBodies` 是相对角色身长的显示宽度，默认 0.18，必须为正数。不填 `bodyType`、`collision`、`anchors` 或 `physics`。`food_treat.png` 编译为 `food_treat.toy/`，同其他玩具包一起导入及随应用内置；缺少食物包时隐藏 🍗、禁用菜单「喂冻干」并记录日志。

动态 `physics` 必填 `density`（kg/m²）、`restitution`、`friction`、`linearDamping`、`angularDamping`；球另填 `rollingResistance`。质量由 Box2D 按密度和面积计算，不另存质量。

**暂定，M6 上机调**：球密度 1.0、弹性 0.45、摩擦 0.6、线阻尼 0.1、角阻尼 0.3、滚动阻力 0.02；挂件密度 0.3、弹性 0.1、摩擦 0.4、线阻尼 2.0、角阻尼 3.0。杆子不填这些值。绳子不在 toy.json 里：Physics 的默认值为 12 节，每节密度 0.1、线阻尼 0.5、角阻尼 1.0，节间旋转关节；绳只与地面和墙碰撞，不与猫碰撞。

## 人工覆盖

`overrides.json` 的 `format` 为 `mycats.overrides/1`，`clips` 是按动作 id 索引的映射，`gaitSpeeds` 是按步态动作 id 索引的身长/秒映射，可选 `pairClips` 按双宠动作 id 索引手动站位；每端使用 `first` 或 `last` 两只站位，并同时给 `firstScales` 或 `lastScales` 两只的缩放；站位脚点是源双宠画面宽、高的 0–1 比例，缩放项 `{ "character":角色 ID, "relativeHeight":数字 }` 是该猫在双宠源画面中的归一化高度除以它在单只源姿势图中的归一化高度。手动缩放需要可读取原始单只姿势图。每个 `clips` 项可选：

- `firstFit`、`lastFit`：`{ "scale":数字, "translateX":数字, "translateY":数字 }`，覆盖首/尾拟合；`scale` 是无单位等比倍率，`translateX/Y` 分别是源帧宽、高的有符号比例，范围 [-1,1]；正值向右/下，负值向左/上，重编对齐画布、关联姿势图、片段、遮罩、拟合质检和缩略图。
- `loopRange`：覆盖循环区间，重编关联段落、遮罩及接缝报告。
- `pawPoints`：覆盖爪子关键帧，每项为 `{ "frame":帧号, "point":{"x":数字,"y":数字}, "group":整数 }`；`group` 可省略，默认 0。帧号是源视频重采样到 24 fps 后的帧号，点为源帧宽、高的 0–1 比例。同一 group 的首尾关键帧（含两端）之间逐帧线性插值，构成一个出手期；不同 group 为不同出手期，其时间范围不得重叠。手动覆盖不依赖自动出手期；逐帧覆盖默认 group 0 仍有效。源帧不在输出段落内时报错，重编动作清单和爪子轨迹报告。
- `gaitSpeeds`：覆盖角色的步态速度，重编角色清单和相关报告。
- `knownIssues`：可选字符串数组，用于把已确认的素材问题写进该段报告，不改变画面处理；重编报告并标为警告。

覆盖是编译输入，不是编译产物：其位置用源画面归一化坐标，而非输出包像素。拟合按源帧中心等比缩放后再平移。编译优先读取素材目录里的覆盖文件；若没有，则读取已有输出包里的 `overrides.json` 并带入新包。覆盖文件只记录人工输入，不替代校验。

## 质检报告

`report.json` 的 `format` 为 `mycats.report/1`；顶层 `result` 为 `pass`、`warning` 或 `fail`，`entries` 数组逐段记录：`clip`、可选 `firstFit` / `lastFit`、可选 `firstIoU` / `lastIoU` / `loopIoU`、`sourceFrameRate`、`movingRange`、`stableRange`、`loopRange`、`shortLoopCandidate`、`longLoopCandidate`、`edgeFrames`、`specks`、`result`、`reasons`、可选 `knownIssues`，以及可选路径 `firstPoseThumbnail`、`firstThumbnail`、`lastThumbnail`、`lastPoseThumbnail`、`pawThumbnail`。候选项记录 `range`、`iou`、`meanRGBDifference` 和 `selected`；长候选不存在时省略。可选 `pair` 记录出入口身份置信度、两只缩放相对差、相对姿势参考的比例、出口脚点相对入口位移和 D/S 前景面积开方等效尺度。D/S 值在不拆分遮挡角色下仅是面积等效估计。`specks` 记录逐帧删除块的累计次数 `distanceOnly`（仅远离）、`belowOnly`（仅脚下）、`both`（两者皆满足）和 `removedPixels`；不是跨帧追踪后的独立物件数。报告的 `firstFit`、`lastFit` 仍有 `scale` / `translateX` / `translateY`：scale 是源帧相对姿势图的倍率，平移是观察到的位移换算到最终包画布像素后的数值，仅用于诊断，不供运行时再次变换；它与输入覆盖的归一化平移不是同一单位。`report.html` 是同一结果的人类可读版本；失败时禁止启用角色。

## 夏树角色说明示例

以下字段与数字摘自本机实际编译的 `xiashu.character/character.json`；为简短省略了其他必填字段、`bat.strike.pawPoints` 和其余动作，因此这只是摘录，不能直接当完整清单使用。

```json
{
  "format": "mycats.character/1",
  "id": "xiashu",
  "canvas": {
    "height": 640,
    "width": 640
  },
  "clips": [
    {
      "id": "idle",
      "type": "loop",
      "fromPose": "front",
      "toPose": "front",
      "capabilities": [
        "idle"
      ],
      "segments": [
        {
          "file": "clips/idle/loop.mov",
          "frames": 122,
          "name": "loop"
        }
      ],
      "loopRange": {
        "end": 122,
        "start": 0
      }
    },
    {
      "id": "walk",
      "type": "gait",
      "fromPose": "side",
      "toPose": "side",
      "capabilities": [
        "move.walk"
      ],
      "segments": [
        {
          "file": "clips/walk/intro.mov",
          "frames": 28,
          "name": "intro"
        },
        {
          "file": "clips/walk/loop.mov",
          "frames": 20,
          "name": "loop"
        },
        {
          "file": "clips/walk/outro.mov",
          "frames": 11,
          "name": "outro"
        }
      ],
      "loopRange": {
        "end": 77,
        "start": 57
      },
      "gaitSpeed": 0.5
    },
    {
      "id": "bat",
      "type": "strike",
      "fromPose": "side",
      "toPose": "side",
      "capabilities": [
        "play.strike.forward"
      ],
      "segments": [
        {
          "file": "clips/bat/once.mov",
          "frames": 98,
          "name": "once"
        }
      ],
      "strike": {
        "activeRanges": [
          {
            "end": 45,
            "start": 9
          }
        ],
        "direction": "forward"
      }
    }
  ]
}
```

## 导入与包级重编

命令行的输出根目录下，`sources/` 是编译器自己的源素材缓存，`sources/manifest.json`（`mycats.sources/1`）逐文件记录相对路径、SHA-256、导入来源绝对路径和 UTC 导入时间，并记录各输出包上次成功编译的指纹与时间。输入目录只读；完整素材目录或带原类别目录名的局部返工包都复制到缓存中，同名文件替换缓存，补丁没有携带的文件不删除。已缓存文件若在编译器之外被修改或丢失，会拒绝继续并指出路径，而不是拿旧哈希冒充新素材。

重编以包为单位：角色的任一输入文件、适用覆盖文件或编译器版本指纹变化时，重编整个角色；原样未变且输出通过校验的角色跳过。双宠自己的输入变化，或任一角色的源姿势图、编译后姿势图/画布变化时，重编双宠包；普通动作变化但上述双宠依赖未变时可跳过。每个玩具只看自己的输入文件。未变的输出必须先通过完整 validate 才可跳过。编译失败不替换先前可用包，失败报告单独写入 `.failed` 目录；缓存保留新输入以便纠错后重试。输出包先在临时目录完整构建、校验，再替换旧包。

`source` 路径和时间仅为本机溯源，不是联网地址。导入时使用缓存目录内的文件锁；进程异常退出后锁由系统释放。编译器算法或格式更改时必须更新对应的编译器版本指纹；仅影响角色的算法（如爪子方向投影）使用角色专属指纹，不无故重编玩具。M8 的 App 导入复用同一机制，输出根目录为 `Application Support/MyCats/`，对应源缓存为 `Application Support/MyCats/sources/`。

## 第二阶段角色包 v2（N2）

角色包新增 `meowyard.character/2`；读取器仍支持 `mycats.character/1`，原版数据和语义不变。v2 的画布坐标与本文件“公约”一致。

- `poses[].purpose` 增加 `held`、`air`、`low`、`eat`；`anchor` 是 `foot` 或 `grip`；当 anchor 为 `grip` 时 `grip` 为画布像素点。`dangle` 取面朝右时前方 40% 里最高前景点，再向下移坐高的 3%；`held` 取前景包围盒上三分之一的中心。
- `clips[].trim` 为 `{ "leadingFrames": 整数, "trailingFrames": 整数 }`，源视频按 24 fps 重采样后的首尾删帧数；`playbackRate` 范围 1–2。循环与步态仍按 v1 的切段规则，自动倍率固定为 1；只有显式 override 才可修改循环与步态倍率。
- `body.jump` 可选，`upSittingHeights` 和 `forwardBodyLengths` 分别是坐高、身长的倍数。`quickActions` 是 emoji 数组，实际显示仍须检查相应角色能力与玩具包。
- `personality` 是 `personality.json` 的结构化内容；允许数字、字符串、布尔、数组、对象和 null 原样往返，不压成数字字典。没提供时默认 `startle=0`、`holdToleranceSec=0`、`foodGait="walk"`。为兼容现有 v1 剧本评分，读取器把 `scriptWeights` 映射到现有剧本 id：
- `personality.heldEffect` 可选，为 `hearts`、`zzz` 或 null；省略/null 表示被抱时没有特效。其他值写入导入警告，运行时不显示。
- `personality.groom.durationSec`、`personality.groom.intervalMin`、`personality.sleep.durationMin` 均为两个正数构成的升序范围。默认分别是 `[15,40]` 秒、`[8,15]` 分钟、`[10,25]` 分钟；未填写时使用 `Resources/config/needs-default.json`。实际睡眠期间的精力回复速率由 `drives.energy.riseSleepingPerMin` 配置。

| v2 类别 | v1 剧本 id |
| --- | --- |
| toy | toy_ball、toy_lure |
| social | greeting、sleep_next、cuddle、groom_each_other、play_fight |
| sleep | sleep |
| selfcare | groom |
| object | folder_perch、folder_beside、folder_nap |
| 其他 | 保留该名称，不丢弃原始 v2 字段 |

- `fallbacks` 每项包含 `capability`、`fromPose`、`clip`、`crossfadeFrames`。站姿或睡姿的拎起/抱起素材缺失时，记录对应该能力从该姿势以 6 帧淡入淡出进入坐姿版本；没有坐姿版本则不虚构能力。
- `overrides.json` 可按 clip 添加 `trim` 与 `playbackRate`；可选 `grips` 映射姿势名到最终 640 画布像素点。修改后须重新编译角色包及报告。
- `report.json` 对每段增加 `trim`、`playbackRate`、`colorFallback`；`report.html` 显示首尾删帧数、倍率及遮罩/颜色判定口径。报告 `firstIoU` / `lastIoU` 使用实际输出的首尾帧；`appendixFirstIoU` / `appendixLastIoU` 对原始首尾帧，在 360×360 上直接按 A/B/C 中心缩小 0.70、新姿势 1.00 计算 IoU，用于和附录 A 的 720×720 口径对照。
- 低动作量步态的颜色变化阈值为归一化 RGB 平均差 0.002（约 0.51/255）；依据夏树 `stalk` 的平滑颜色变化最低约 0.00247，低于全部观测运动值以避免误判静止。报告的 `reasons` 记录触发、阈值和依据。单次动作遮罩运动跨度不足 12 帧时也先检查颜色，避免如小东西 `alert` 只留下 4 帧；若颜色也找不到运动，则不剪。
- `fallbacks` 是供后续拎抱执行器使用的包级降级描述；N2 不启动 App，实际六帧过渡留待 N4 的运行时接线和真机验证。
- `leap`（F）沿用 `anchor: "foot"`；其编译对齐脚点取 alpha ≥ 0.5 前景最低一行左右端点的中点。Body 后续让这一点沿抛物线运动，落地段接回侧面站姿脚点；v1 的 `foot` 字段仍必填。

### 自带包构建标记

发布脚本在每个自带包目录放 `.mycats-builtin-build`，内容为十进制构建号；旧包没有标记时视作 0。此文件不改变包格式版本。启动升级时先比较格式版本，再比较构建号；同格式同构建不替换。升级备份保留原包，用户导入的不同 id 包不受影响。
