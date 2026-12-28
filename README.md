# FPGA 视觉台球与双路线迷宫

把平板放在摄像头下，移动橙球，独立显示器会在实拍画面上标出瞄准点和推荐球袋。换成迷宫，随手画一堵墙，屏幕上的路线随之改变。**断开上位机控制后，板卡仍能根据画面完成直入推荐、首碰预览和迷宫寻路。**

本项目基于安路 HX1P35A 和 SC500CS 摄像头。平板提供可重复的光学场景，FPGA 负责取像、识别、几何计算和 HDMI 输出。可选的 Python 上位机通过 USB 串口增加多球推演、参数调节和结果核对。

[先试平板](#先试平板) · [构建板端工程](#构建板端工程) · [独立演示](#独立演示) · [上位机协同](#上位机协同) · [代码导读](#代码导读)

## 数据从哪里来

```mermaid
flowchart LR
    T[平板场景] -->|光学画面| C[SC500CS]
    C -->|MIPI| F[FPGA 采集与图像处理]
    F --> R[球心与杆向 / 迷宫格点]
    R --> S[台球几何求解 / BFS]
    S --> O[图层叠加]
    F --> O
    O -->|HDMI| D[独立显示器]
    R -->|USB B 串口| P[上位机]
    P -->|可选轨迹与设置| O
    T <-->|可选局域网同步| P
```

| 功能 | 仅用板卡 | 接入上位机后 |
| --- | --- | --- |
| 推荐进袋 | 四点校正，遍历六袋，构造假想球，给出直接进袋的瞄准方向 | 复核遮挡与整杆结果，最多列出两种直入或一库候选 |
| 看杆向 | 从绿色杆尾指向白球，查找三颗目标球中的首碰球，画到首个库边 | 按当前力度模拟减速、碰撞、反弹、入袋和停止位置 |
| 迷宫 | 识别 19 × 9 格墙体与端点，求最短路和一条可用的绕行路线 | 还原板端图层，与平板独立验路的步数、墙格数对照 |
| 画面 | 自动曝光、白平衡、反光补偿、灰度和边缘效果 | 调节增益、识别阈值和画质，查看串口状态及诊断信息 |

局域网是可选的。平板可以同步角度设定、力度、球数、操作和结果。视觉求解使用摄像头测得的坐标。平板不会把球心坐标、整张迷宫墙表或未来轨迹传给求解器。

## 先试平板

只体验台球和画迷宫时，准备 Python 3.10 或更新版本即可。在仓库根目录执行以下命令。

```powershell
python tools/pack.py
```

把生成的 `tablet/ORACLE.html` 复制到平板，用支持本地 JavaScript 的浏览器横屏打开。离线页面可以摆球、转杆、击球、编辑迷宫和验路。实时视觉叠加要看连接 FPGA 的独立屏。

## 构建板端工程

### 硬件和依赖

| 项目 | 已使用的配置 |
| --- | --- |
| 板卡 | HX1P35A，TD 器件设置为 `PH1P35MDG324`，速度等级 `-3` |
| 外围 | SC500CS、板载 DDR2、HDMI 显示器，协同时使用 FT2232H 的 B 通道 |
| 工具 | Windows、安路 Tang Dynasty 6.2.1、有效的 PH1 综合授权、Python 3.10+ |
| 参考工程 | HX1P35A 2026 随板资料中的 `7_lab_ex_2026_nosoft/lab_hd_1_mipi_hdmi.zip` |
| 字模 | Windows 本机的微软雅黑粗体 `msyhbd.ttc` 和 Bahnschrift `bahnschrift.ttf`，由 Pillow 在本地生成 |

请使用**全英文且不含空格的短路径**。TD 对中文工程路径有限制。保留官方 ZIP 的原始目录结构，构建脚本会按文件名和 SHA-256 检查所需输入。无需解压整个示例包。

### 生成工程

```powershell
git clone https://github.com/HughZZY/fpga-billiards-maze-vision.git
cd fpga-billiards-maze-vision
python -m pip install -r requirements.txt
python tools/prepare.py "D:\SDK\lab_hd_1_mipi_hdmi.zip"
```

把最后一行的路径换成本机随板示例包的位置。脚本从 ZIP 读取必需文件，应用板级改动，复制本仓库 RTL，并在本机生成显示字模和色调曲线。用 TD 的 **File → Open Project** 打开 **`build/camera.al`**，检查顶层为 `design_top_wrapper`。

- 仓库中的 `fpga/camera.al.in` 是模板。所有 TD 工作文件都写入 `build/`。
- 修改算法时编辑 `fpga/rtl/` 并重新执行 `prepare.py`。重新生成会覆盖 `build/` 内的同名源文件，先保存你在 TD 里做的改动。
- 需要上板时，在 TD 里依次完成综合、布局布线、时序检查、生成 bitstream 和下载。仓库不包含预编译比特流。

### 不接板子验证综合

在仓库根目录运行。将第一行改成有有效授权的 TD 命令行程序路径。

```powershell
$td = "D:\Anlogic\TD6.2.1\bin\td_commands_prompt.exe"
Push-Location build
try {
    & $td ../tools/synth.cmds
} finally {
    Pop-Location
}
```

脚本读取引脚、时序和 DDR2 约束，执行 `optimize_rtl`、`optimize_gate`，生成 `gate.db`、`gate_area.rpt` 和 `gate_timing.rpt`。检查本轮日志中的错误、两次优化完成记录和文件生成时间。综合报告中的时间余量是估计值，最终时序要查看布线后的报告。

### 本次复现结果

使用 HX1P35A 2026 随板示例包与 TD 6.2.168116，按上述步骤重新生成工程。TD 解析了 109 个 HDL 文件，完成 RTL 优化、门级优化和门级数据库导出，综合日志中有 0 个错误。仍有 10 条 `HDL-7225` 关键警告，涉及顶层信号先引用后声明。本次复现止于综合，未重新执行布局布线或板上验证。

如果能打开工程，到了 `optimize_rtl` 却出现 `RUN-8008 License expired`，请确认启动的 TD 实例具有有效的综合授权。电脑上装有多个版本时，核对日志开头的可执行文件路径。

## 独立演示

1. 将平板横放在摄像头下，接好板卡 HDMI。让四个粉色标记同时入镜，尽量正对平板，避开顶灯倒影。先从一颗目标球开始。
2. **SW2 置低，SW3、SW4 置高**。使用数码管时把 SW6 拨到数码管侧。等 LED3 熄灭，板卡通过硬件门控屏蔽主机写入，仍可向电脑发送测量数据。
3. 在「推荐进袋」下移动橙球，观察袋号、角度和两段引导。按 KEY2 切到「看杆向」，滑动平板左侧转杆区。蓝线跟随母球方向，首碰后绿线表示目标球方向。数码管左侧为建议角度，右侧为实测杆向。
4. 从台球按两次 KEY4 到迷宫，平板也切换到迷宫。先不点「验路」，在当前路线中间画墙。观察青色最短路和黄色绕行段，再用平板验路对照步数。试着封死出口，然后撤销这笔墙。

| 按键 | 无主机控制时的作用 |
| --- | --- |
| KEY1 | 循环切换原图、灰度、突出球色、黑底轮廓、原图描边、反色、过曝提示、霓虹边缘 |
| KEY2 | 台球切换推荐进袋和看杆向，其他场景切换分屏对比 |
| KEY3 | 锁定或释放当前结果，画面页可冻结或恢复 DDR 图像 |
| KEY4 | 依次切换台球、拦截、迷宫、图像处理 |

### 如何解读路线

- **台球**。四点定位把球心投影到 960 × 480 的球桌坐标系。对每个袋口，沿目标球到袋口的反方向退一个球直径（36 单位），得到碰撞瞬间白球中心应在的位置。板端复用定点除法器、开方和 CORDIC 运算单元求出杆角度与切角。独立直入推荐不复核其他球对整条路线的遮挡。
- **迷宫**。板卡从画面采样 19 × 9 格，在消隐期通过 FIFO 做四邻域 BFS，沿父方向回溯最短路。再从主路寻找能绕开较长一段主路的分支，允许两条路线共用入口和出口。备选路线可能与最短路等长，也可能不存在。仅支持本项目的标记、配色和网格规格。

## 上位机协同

已安装依赖且板卡运行对应设计时，将 SW2 拨高、保持 SW3 和 SW4 为高，双击 `Start.cmd`。控制台默认地址为 [127.0.0.1:17635](http://127.0.0.1:17635/)。如果自动识别不到串口，可以显式指定板卡 B 通道的端口号。

```powershell
.\Start.cmd --port COM5 --cpu
```

- **不配对**。平板仍可离线使用。把当前力度手动填到控制台，转杆时观察蓝、绿预测线与终点。金色点列表示瞄准参考，选择推荐后还要另按「出杆」。
- **同一局域网**。点「连接平板」，选择平板可达的电脑局域网地址，用平板打开生成的临时链接。只在可信网络使用，服务重启后重新配对。需要二维码可额外安装 `opencv-python`。
- **核验预测**。选择有效的板端主直入路线，锁定，点「采用推荐」，等两端同步后再出杆。保留锁定至结果写入记录。比较角度误差、目标袋和实际落袋。可选的 CUDA 加速需要支持 CUDA 的 PyTorch，默认支持 NumPy CPU 路径。

推演采用固定摩擦系数 0.125，按每秒 240 步计算，不模拟旋转。直入概率是对球心和力度施加扰动后的模型统计，不代表真实台球的命中率。上位机的相机预览使用串口缩略图，分辨率和刷新率都低于独立屏。

## 代码导读

| 从这里开始 | 重点 |
| --- | --- |
| [oracle_core.v](fpga/rtl/oracle/oracle_core.v) | 总控、SW2 主机隔离、心跳、场景切换和模块连接 |
| [oracle_measure.v](fpga/rtl/oracle/oracle_measure.v) · [oracle_guard.v](fpga/rtl/oracle/oracle_guard.v) | 颜色掩码、质心、亚像素保留和定位有效性 |
| [oracle_rectify.v](fpga/rtl/oracle/oracle_rectify.v) · [oracle_plan.v](fpga/rtl/oracle/oracle_plan.v) | 四点透视校正、六袋候选评分及角度计算 |
| [oracle_ray.v](fpga/rtl/oracle/oracle_ray.v) · [oracle_maze.v](fpga/rtl/oracle/oracle_maze.v) | `oracle_beam` 首碰预测、迷宫搜索与回溯 |
| [oracle_lines.v](fpga/rtl/oracle/oracle_lines.v) · [oracle_capture.v](fpga/rtl/oracle/oracle_capture.v) | 图层绘制、串口数据包和迷宫路线图层回传 |
| [曝光控制](fpga/rtl/uics500_cfg/vision_auto_exposure_top.v) · [白平衡](fpga/rtl/oracle/oracle_neutral.v) · [显示效果](fpga/rtl/oracle/oracle_effects.v) | 采光、色彩和独立显示处理 |
| [board.delta](fpga/board.delta) · [prepare.py](tools/prepare.py) | 参考文件清单、顶层接线和引脚改动。生成后的顶层在 `build/user_source/hdl_source/design_top_wrapper.v` |
| [server.py](host/server.py) · [sight.py](host/sight.py) · [rollout.py](host/rollout.py) · [analysis.py](host/analysis.py) | 上位机串口、候选复核、动力学预测和概率分析 |
| [physics.js](tablet/physics.js) · [maze.js](tablet/maze.js) | 平板台球物理模型和独立验路 |

## 许可

本仓库原创代码按 [MIT License](LICENSE) 发布。安路及米联客参考工程、加密 IP、TD 软件及授权文件、系统字体均由使用者自行提供，适用各自的许可。仓库不分发这些文件，也不包含测试录像、板卡读数、综合数据库或烧录文件。
