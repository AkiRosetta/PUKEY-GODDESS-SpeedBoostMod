# 《酒鬼女神的酒诡》动画加速 Mod（SpeedBoostMod）

面向《酒鬼女神的酒诡》（`PUKEY_GODDESS_SHOT_TRICK`，Steam AppID `4150720`）的纯运行时动画加速插件，基于 [UE4SS v4.0.0](https://github.com/UE4SS-RE/RE-UE4SS)。

**不修改游戏本体资源、可执行文件或任何存档**，一键安装与一键卸载，随时可完整还原。

- **已验证游戏版本**：Unreal Engine `5.8.4-58902052+++UE5+Release-5.8`（Windows 64 位）
- **下载地址**：前往本仓库右侧 **[Releases](https://github.com/AkiRosetta/PUKEY-GODDESS-SpeedBoostMod/releases)** 页面下载最新版 `SpeedBoostMod_v1.0_PUKEY_GODDESS_SHOT_TRICK.zip` 一键安装包。

---

## 功能特性

1. **战斗动画定向加速（默认 `2.0x`，支持 `1.5x–4.0x`，步进 `0.5x`）**
   - 从选酒诡卡结算进入选酒杯、或直接选择「对决」进入选酒杯起，至双方喝酒结算到下一轮开始期间自动加速。
   - 正常选牌、对话和菜单操作保持原速。
2. **音画同步加速且不变调（最高支持 `4.0x`）**
   - 音效与梵醺儿语音随倍速同步加速，并通过自研 `SpeedPitchDSP.dll`（双读头 Hann 交叉淡化 WSOLA）实时保持原音高。
   - 内存中原子解除 UE5 默认 `2.0x` 音高上限至 `4.0x`（不改动磁盘上的游戏 exe），若游戏未来更新导致特征码变化则自动安全回退。
3. **战败/爆酒自动恢复原速**
   - 任意一方醉酒度达到上限触发战败时，从该回合醉酒度上升音效开始自动切回 `1.0x` 原速。
4. **打开菜单瞬时回原速**
   - 加速期间按下 `ESC` 打开游戏菜单或设置界面时，同步切回 `1.0x` 原速，不影响菜单语音正常播放。
5. **右上角恶魔硬币快捷倍速按钮**
   - 仅在开启「动画加速」、处于对局中且菜单未打开时显示；绝不遮挡或拦截游戏内鼠标点击。
   - 点击即可直接循环切换倍速：`2x → 2.5x → 3x → 3.5x → 4x → 1x → 1.5x → 2x`。
   - 翡翠绿 = 加速档位，银灰 = 临时 `1x` 原速，悬停时亮玫红；与设置页双向实时同步。
6. **原生风格设置界面集成（支持中 / 英 / 日自动适配）**
   - 集成在「设置 → 声音设置」左侧下方，包含「动画加速」总开关与 `1.5x–4.0x` 倍速滑动条；关闭总开关时滑动条自动变暗并锁定。
7. **应急快捷键**
   - 按 `F8` 随时一键开关动画加速（状态自动同步到设置页、硬币图标和 `config.ini`）。

---

## 快速安装（推荐）

1. 前往 **[Releases](https://github.com/AkiRosetta/PUKEY-GODDESS-SpeedBoostMod/releases)** 下载一键安装包 `SpeedBoostMod_v1.0_PUKEY_GODDESS_SHOT_TRICK.zip`。
2. 在 Steam 库中右键《酒鬼女神的酒诡》→ **管理** → **浏览本地文件**，打开游戏根目录（能看到 `PUKEY_GODDESS_SHOT_TRICK.exe`）。
3. 将压缩包解压到该游戏根目录下（解压成子文件夹或直接散解压均可）。
4. 双击运行 **`一键安装Mod.bat`**，等待提示安装完成即可从 Steam 正常启动游戏。
   - 未装过 UE4SS 的玩家：自动完整安装 `dwmapi.dll`、`ue4ss\` 与 `SpeedBoostMod`。
   - 已装过 UE4SS 或其他 Mod 的玩家：自动保留原有的 UE4SS、其他 Mod 与 `config.ini`，仅增量安装并写入 `mods.txt`。

> 也可手动安装：将压缩包中 `放入游戏_Binaries_Win64目录\` 内的 `dwmapi.dll` 和 `ue4ss` 文件夹复制到 `PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\` 目录即可。

---

## 一键卸载

1. 关闭游戏。
2. 双击运行解压目录中的 **`一键卸载Mod.bat`**，输入 `Y` 回车确认。
   - 若仅安装了本 Mod，脚本会自动删除 `dwmapi.dll` 和整个 `ue4ss\` 文件夹，恢复 100% 原版状态。
   - 若检测到你同时安装了其他第三方 UE4SS Mod，脚本会自动保留 UE4SS 与其他 Mod，仅移除 `SpeedBoostMod` 并清理 `mods.txt`。

---

## 配置文件说明

位于 `Binaries\Win64\ue4ss\Mods\SpeedBoostMod\config.ini`：

```ini
[SpeedBoost]
Enabled=true       ; 是否默认开启加速（true / false）
Multiplier=2.0     ; 默认倍速（1.5 / 2.0 / 2.5 / 3.0 / 3.5 / 4.0）
KeepPitch=true     ; 是否启用保调 DSP（建议保持 true）
RouteAudio=true    ; 是否将音效与语音路由至保调处理（建议保持 true）
DebugLog=false     ; 是否输出调试日志（默认静默不写盘，排查问题时可改为 true）
```

---

## 仓库目录结构

```text
├── Mod/
│   └── SpeedBoostMod/
│       ├── config.ini          # 默认配置（静默模式）
│       └── Scripts/
│           └── main.lua        # UE4SS Lua 核心逻辑（状态机、UI 注入、硬币 HUD、音画同步）
├── src/
│   └── SpeedPitchDSP.cpp       # 实时保调 WSOLA DSP 与内存 ClampPitch 原子补丁源码（C++17）
├── scripts/
│   ├── 一键安装Mod.bat         # 玩家端自动安装脚本
│   ├── 一键卸载Mod.bat         # 玩家端自动卸载脚本
│   └── build_dsp.bat           # 开发者从源码编译 SpeedPitchDSP.dll 的构建脚本
├── LICENSE                     # MIT 开源协议
└── README.md
```

---

## 从源码自行编译 `SpeedPitchDSP.dll`

环境要求：Windows 10/11 64 位 + Visual Studio 2022（或 Build Tools for Visual Studio 2022，勾选 C++ 桌面开发工具）。

在仓库根目录执行：

```bat
scripts\build_dsp.bat
```

脚本会自动定位 MSVC x64 工具链并将编译产物输出至 `Mod\SpeedBoostMod\SpeedPitchDSP.dll`。

---

## 常见问题排查

1. **进游戏后声音设置里没有「动画加速」或右上角没有硬币**
   - 若为手动安装，请确认文件放在内层 `PUKEY_GODDESS_SHOT_TRICK\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\`（含 `PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe` 的目录），而不是外层根目录。
   - 检查 `ue4ss\Mods\mods.txt` 中 `SpeedBoostMod : 1` 是否位于 `Keybinds : 1` 上方。
2. **倍速超过 `2.0x` 后语音变调或游戏更新后表现变化**
   - `SpeedPitchDSP.dll` 会通过 PE 边界与指令特征码自动校验当前游戏版本；若未来游戏更新导致特征码不匹配，会自动回退至安全模式而不会闪退。
   - 查看 `ue4ss\Mods\SpeedBoostMod\dsp_ready.flag`：`2` 表示 `4.0x` 全档保调生效，`1` 表示回落到 `2.0x` 上限，`0` 表示 DSP 未挂载。
3. **杀毒软件误报 `dwmapi.dll` / `UE4SS.dll` / `SpeedPitchDSP.dll`**
   - 属于 UE4SS 代理注入 DLL 与本地音频 Hook DLL 的常见误报，可核对 Release 内的 `文件校验清单.txt`（SHA256）或自行从本仓库源码编译确认。

---

## 许可协议

- 本项目源码采用 [MIT License](LICENSE)。
- Release 一键安装包中附带的 [UE4SS v4.0.0](https://github.com/UE4SS-RE/RE-UE4SS) 运行时组件遵循其自带的 MIT 许可协议（见包内 `ue4ss\LICENSE`）。
