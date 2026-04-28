# Dust / 尘起

一个用 Godot 搭起来的卡牌对战项目。

更具体一点说：这里面有神器、能力骰、触发时点、显式 prompt、规则落地、以及一整套努力不让结算现场失控的代码。

如果你第一次进这个仓库，先别慌。它不是迷宫，只是文档长得比封面更积极。

## 这项目是干什么的

`Dust` 目前是一个围绕《尘起》规则做实现的项目，重点在于：

- 把卡牌与神器效果从“文字描述”落到“可执行规则”。
- 把玩家必须确认的动作都变成显式交互，而不是让系统偷偷替你拍板。
- 把复杂时点、攻击链、充能、触发、取消、真实伤害这些容易打起来的部分，收进统一逻辑里。

当前主工程入口是 `project.godot`，默认主场景是 `Scenes/MainLobby.tscn`。

## 快速开始

### 运行环境

- Godot `4.6.2 stable`
- Windows PowerShell

### 本地启动

直接用 Godot 打开根目录下的 `project.godot` 即可。

### 命令行冒烟

如果你不想先点编辑器，也可以直接跑 headless 检查：

```powershell
./Godot_v4.6.2-stable_win64_console.exe --headless --path . --script res://Scripts/Tools/HeadlessRunner.gd smoke
```

如果你知道自己在干什么，还可以继续跑指定场景：

```powershell
./Godot_v4.6.2-stable_win64_console.exe --headless --path . --script res://Scripts/Tools/HeadlessRunner.gd run_scenario 021_charge_progression
```

## 仓库地图

| 位置                                | 作用                                                                     |
| --------------------------------- | ---------------------------------------------------------------------- |
| `project.godot`                   | Godot 工程入口。没有它，Godot 只会礼貌地看着你。                                         |
| `Scenes/`                         | 场景文件，包含大厅、战斗、构筑，以及一些预制件。                                               |
| `Scripts/`                        | 核心逻辑与界面脚本所在地。真正会让你开始认真皱眉的地方。                                           |
| `Scripts/Core/`                   | 规则内核，包含 `MatchEngine`、`ArtifactResolver`、`RulesReducer`、`TimingPoint`。 |
| `Scripts/Autoloads/`              | 全局单例脚本，负责目录数据、网络、游戏管理等常驻能力。                                            |
| `Scripts/Tools/HeadlessRunner.gd` | 无头测试入口，适合回归、冒烟、批量场景验证。                                                 |
| `Scenes/Prefabs/`                 | 一些可复用组件，比如神器卡面与骰子节点。                                                   |
| `Assets/`                         | 图片等资源。美术在这里，显卡压力也在这里。                                                  |
| `docs/`                           | 文档区。建议常驻打开，因为很多“为什么这样做”都在这里。                                           |
| `tools/`                          | 辅助脚本与分析工具，主要是 PowerShell 和 Python。                                     |
| `cards.json`                      | 卡牌与神器数据核心来源之一。很多逻辑最终都得回到它。                                             |
| `dust_cards.db`                   | 本地数据库文件，用途偏数据侧。                                                        |

## 文档导航

仓库里目前的 `.md` 文档不多，但都挺能打：

| 文档                          | 位置                               | 你会在里面看到什么                                               |
| --------------------------- | -------------------------------- | ------------------------------------------------------- |
| `README.md`                 | `./README.md`                    | 也就是你现在看的这份。负责把新人从“我是谁我在哪”扶到“行，我知道先看什么了”。                |
| `logic_mindmap.md`          | `docs/logic_mindmap.md`          | 全局规则思维导图。适合先建立世界观，再决定从哪一坨规则开始头疼。                        |
| `交互逻辑设计.md`                 | `docs/交互逻辑设计.md`                 | FAQ 驱动的交互设计文档，重点讲 prompt、选择权归属、非法输入回退、UI 提示约束。想改交互前先看它。 |
| `后续计划.md`                   | `docs/后续计划.md`                   | 当前进展与下一步计划。适合判断项目做到哪了，以及还有哪些坑正在排队。                      |
| `神器实现规范.md`                 | `docs/神器实现规范.md`                 | 神器实现总规范。它像项目里的规则审判长，优先级很高，语气也很认真。                       |
| `artifact_timing_matrix.md` | `docs/artifact_timing_matrix.md` | 神器时点矩阵快照，展示当前 C/A 神器在各类 timing point 上的注册情况。排查触发窗口时很好用。 |

除了这些 `.md`，`docs/` 里还有几份经常会一起被打开的配套文件：

| 文件                              | 位置                                   | 作用                                    |
| ------------------------------- | ------------------------------------ | ------------------------------------- |
| `artifact_timing_registry.json` | `docs/artifact_timing_registry.json` | 时点矩阵的快照数据源。适合程序化检查。                   |
| `FAQ.txt`                       | `docs/FAQ.txt`                       | FAQ 原始规则整理。`交互逻辑设计.md` 基本就是拿它当裁判。     |
| `reference/`                    | `docs/reference/`                    | 规则书、OCR 结果、文本导出等参考资料。这里是“规则原文别跑”的保险柜。 |

## 建议阅读顺序

如果你是第一次接手这个仓库，推荐按这个顺序看：

1. `README.md`\
   先确认目录结构、项目入口和文档位置，避免一上来就在 `Scripts/Core/` 里迷路。
2. `docs/logic_mindmap.md`\
   先建立规则全貌，不然你会在“这东西为什么能触发两次”这件事上怀疑人生。
3. `docs/交互逻辑设计.md`\
   明确交互原则，尤其是“谁来选”“什么时候弹 prompt”“非法输入怎么回退”。
4. `docs/神器实现规范.md`\
   真正开始做具体神器前，最好先和这份文档达成和平共处。
5. `docs/后续计划.md`\
   看当前进展与已完成回归，避免重复造轮子，或者重复踩同一个坑。
6. `docs/artifact_timing_matrix.md`\
   当你开始排查触发时点、持续监听和注册覆盖率时，再打开它会特别顺手。

## 如果你准备改代码

以下几个文件通常是高频入口：

| 文件                                 | 说明                             |
| ---------------------------------- | ------------------------------ |
| `Scripts/Core/MatchEngine.gd`      | 对局流程核心。很多结算和状态推进都从这里经过。        |
| `Scripts/Core/ArtifactResolver.gd` | 神器效果的重要落点。你要改神器，大概率会来这里报到。     |
| `Scripts/Core/RulesReducer.gd`     | 状态约简与规则处理核心之一。                 |
| `Scripts/Autoloads/CardCatalog.gd` | 卡牌目录与时点注册相关入口。                 |
| `Scripts/Autoloads/GameManager.gd` | 游戏主流程组织与场景侧总管。                 |
| `Scripts/Tools/HeadlessRunner.gd`  | 回归测试与场景脚本入口。不想手点 UI 的时候，它就是朋友。 |

## 仓库小提示

- `release/`、大体积可执行文件和本地工具二进制默认不追踪到 GitHub；它们更适合待在本机，不适合在仓库里占地称王。
- 如果你发现某条规则看起来和实现对不上，优先对照 `cards.json`、`docs/神器实现规范.md`、`docs/reference/`。
- 如果你准备改 prompt 行为，先看 `docs/交互逻辑设计.md`。很多“看起来只是改个提示”的改动，最后都会牵到结算链。

