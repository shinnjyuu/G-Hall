# G-Hall · 原生演出与声学实验

从[两部新作](#双槌指挥与两部新作)、[地狱铃声 · 大编制交响](examples/abyssal_chimes.ghall)、[维也纳金色大厅 · 竖琴独奏](examples/recital.ghall)或[专业录音棚 · 近场拾音](examples/control_room.ghall)开始。Godot 4.8 桌面演出、Three.js 网页版和离线 CLI 共用 Rust 声学核心与 UTF-8 `.ghall` 项目。离线实验继续使用 [examples/m1.ghall](examples/m1.ghall)。

## Windows x64 桌面演出 · M5

在仓库根目录使用 PowerShell。首次运行或更新 Rust、C++、GLB、示例乐谱后，先关闭正在运行的演出，再构建。构建脚本自动设置 D 盘环境并在后台执行 Godot 导入。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-desktop.ps1
& 'D:\dev\godot\godot_console.exe' --headless --path .\desktop\godot --script res://tests/verify_m1.gd
& 'D:\dev\godot\godot_console.exe' --headless --path .\desktop\godot --script res://tests/verify_m2.gd
& 'D:\dev\godot\godot_console.exe' --headless --path .\desktop\godot --script res://tests/verify_m3.gd
& 'D:\dev\godot\godot_console.exe' --headless --path .\desktop\godot --script res://tests/verify_m4.gd
& 'D:\dev\godot\godot_console.exe' --headless --path .\desktop\godot --script res://tests/verify_m5.gd
```

需要打开 Vulkan 演出窗口时，双击仓库根目录的 `G-Hall.cmd`，或手动运行以下命令。启动后先进入项目大厅。点选封面，等乐谱、场馆、光照和播放器全部就绪，画面和声音会一起淡入。默认慢速推轨，听音跟随镜头。

```powershell
& 'D:\dev\godot\godot.exe' --path .\desktop\godot --rendering-method forward_plus --rendering-driver vulkan
```

| 操作 | 按键 |
| --- | --- |
| 返回大厅，结束演出或取消加载 | Esc |
| 演出与创作工作台互切 | Tab |
| 校验并保存本地工程 | 工作台 Ctrl+S |
| LIVE 仿真与 LAB 科学听音对照 | P |
| 暂停或继续、切换循环 | Space、L |
| 黄金听众席、舞台近景、包厢俯瞰、舞台回望 | 大厅 1–4 |
| 调音台主控位、乐器特写位、侧角暖光位 | 录音棚 1–3 |
| 慢速推轨、弧形升降、导演巡演 | C 循环切换 |
| 镜头跟随、near、mid、far | M 循环切换 |
| 隐藏或恢复控制条、AgX / ACES 对照 | H、T |

播放时 HUD 自动淡出，移动鼠标可唤回。换场馆时用 Esc 返回大厅，等旧音频、视口和场馆释放后再选另一场。V 已停用。演出快捷键在工作台内让给源码编辑器，工作台有独立的镜头、听音与播放控件。

### 双槌、指挥与两部新作

双击 `G-Hall.cmd`，在精选演出第二排选曲。按 `1` 看全团和指挥，`2` 看首席，`4` 从乐队回望指挥台。按两次 `M` 锁定 mid 机位，便于对照离线试听。

- [G 弦上的咏叹调 · 庄严弦乐版](examples/air_on_g_transformed.ghall) 保留 D 大调，50 BPM，共 18 小节。按 [BWV 1068 第二乐章公版四声部总谱](https://s9.imslp.org/files/imglnks/usimg/5/5f/IMSLP04192-Bach-air-a4.pdf) 取第二结尾，省略段落反复。第一小提琴四席，第二小提琴和中提琴各两席，另有两席大提琴和两席低音提琴按八度叠奏通奏低音。开头一弓延续四拍半，末和弦分席收弓。桌面沿用可缩放的弓弦席模型。旧工程 ID 保持不变。
- [新东京·甘美兰仪式组曲](examples/neo_gamelan_ritual.ghall) 是 120 BPM、24 小节的原创作品。高、中、低三对铜片琴在十六分音符上互补错位，三套竹管琴和三面太鼓分担低音和重拍，两面巨锣留出长尾。第 9、17 小节停止所有新击打，保留声源衰减与大厅余响。交错手法参照[新南威尔士大学的甘美兰演奏介绍](https://www.unsw.edu.au/research/interactive-gamelan/cultural-practice-context)。旋律、律动、音序均为本工程编写。

每个项目至多一条 `conductor maestro pos=0,0.645,-11.98 rot=180,0,0 visual=concert_conductor_v1`。原点为指挥台底部，允许落在地面。指挥不占声部，删除声明或换包均不影响声学计划。[指挥骨架](desktop/godot/conductor_rig.gd) 依据音频采样帧、BPM 和拍号落拍，按传播前的总声部能量控制幅度。4/4 的落点从观众方向看依次为下、左、右、上。双槌乐手用 `player wayan inst=polos visual=concert_malletist_v1` 绑定。各声部按谱内音高从低到高分配到 [10 块铜片或 8 根竹管](assets/blender/build_ritual.py)，快速连击直接换键。

[太鼓与巨锣脚本](assets/blender/build_percussion.py) 输出独立的乐器、双手落槌坐标和新封面。`scripts/build-desktop.ps1 -ReuseInstrumentCache` 可在旧乐器已验收时复用原有乐器缓存，缺失文件仍会生成。改动旧乐器建模脚本后请使用默认构建。[M5 验收](desktop/godot/tests/verify_m5.gd) 对照两套编制、每次落槌、逐拍棒尖和原生声场。第 13–16 小节单独计时。

在下文 D 盘 Rust 环境下可复现两段 48 kHz 双声道 Live 文件。弦乐演奏 86.4 秒，加 4.2 秒尾响。打击乐演奏 48 秒，加 7 秒尾响。

```powershell
cargo build --profile live -p ghall-cli
$out = 'D:\dev\ghall-renders\m5-v2'
New-Item -ItemType Directory -Path $out -Force | Out-Null
$ghall = "$env:CARGO_TARGET_DIR\live\ghall.exe"
& $ghall render examples/air_on_g_transformed.ghall --mode live --mic mid --wav "$out\air_on_g_eva_strings_live.wav"
& $ghall render examples/neo_gamelan_ritual.ghall --mode live --mic mid --wav "$out\neo_gamelan_pure_live.wav"
```

### 地狱铃声 · Abyssal Chimes

在第三张卡片进入原创交响短章。D 弗里吉亚调式的降 E 到 D 下行半音贯穿全曲，属和声引入升 C。92 BPM、4/4、16 小节，共 526 个起音。正曲约 41.74 秒，循环时保留延迟线与房间余响。离线文件另有 4 秒尾音。

| 小节 | 起始时间 | 编排 |
| --- | --- | --- |
| 1–4 | 0.00 s | 后排巨钟、右侧低弦与中后排木管引出动机 |
| 5–8 | 10.43 s | 双竖琴接过前一小节的弱起，大提琴加入脉动 |
| 9–14 | 20.87 s | 双钟、八席弓弦、双长笛和双竖琴全奏 |
| 15–16 | 36.52 s | 竖琴三音和弦、弦乐退场、尾钟消散 |

用 `1` 看全团，`2` 看 Alice 与双钟，`3` 从高处观察 14 个席位。按两次 `M` 从跟随镜头锁定到 mid，用 `P` 对照运弓、气息与滚奏。按 Tab 在乐器树查看当前声学模型，用滚轮浏览下方各声部。复制项目可以保留全部 16 小节。

在下文的 D 盘 Rust 环境执行以下命令，生成与固定 mid 机位对应的 PCM16 双声道试听文件。

```powershell
cargo build --profile live -p ghall-cli
$cli = "$env:CARGO_TARGET_DIR\live\ghall.exe"
$out = 'D:\dev\ghall-renders\m4'
New-Item -ItemType Directory -Path $out -Force | Out-Null
foreach ($mode in 'live','lab') {
    & $cli render examples/abyssal_chimes.ghall --mic mid --mode $mode --wav "$out\abyssal_chimes_$mode.wav"
    & $cli measure examples/abyssal_chimes.ghall --mode $mode --json
}
```

[M4 验收](desktop/godot/tests/verify_m4.gd) 真实推进引子和铺陈，保留乐器与房间的历史。原生计时器的 96 个预热块放在第 9 小节之前，之后 5,870 个 128 帧块覆盖第 9–14 小节。另测 60 Hz 推轨时带 Godot 包装的耗时。64 声部容量另用 16 件乐器的四音和弦做无分配测试。

### Lab 与 Live 对照

三个桌面示范默认使用 Live。两首独奏曲可先按 `2` 看指尖，再用 `M` 锁定固定麦克风。大厅用 mid，录音棚用 near。按 `P` 或点顶栏胶囊，听第四小节 C、E、G 从同时起音变成由低到高的短滚奏。工作台编辑器获得焦点时，`P` 保留给文本输入。切换只影响当次试听，要持久保存请在源码里修改 `performance` 并按 Ctrl+S。

```ghall
performance mode=live seed=42 style=lyrical
player alice inst=harp visual=concert_harpist_v1
```

- 不写 `performance` 时按原始 v1 Lab 渲染。Lab 沿用 960 PPQ 和原激励，无指尖噪声和空气底噪。全局 `performance` 只可声明一次，`seed` 缺省继承 `audio.seed`，当前风格为 `lyrical`。每件乐器最多绑定一名乐手。删掉 `player` 或变更其外观不影响声音。
- [乐句规划](crates/ghall-dsl/src/expression.rs) 在编译期生成另一套同长度事件。Live 的力度、时差、滚奏、拨弦点、张力回落和音准由种子决定。指尖短噪声与滤波空气声使用程序合成，经过同一传播路径。切换时原生引擎以 40 ms 平滑交叉淡化两套同步干声，共用房间历史。C 接口使用 `gh_enqueue` 的命令 5，index 0 为 Lab，1 为 Live。通过 `gh_mode` 确认，`gh_player` 和 `gh_cue` 只读返回绑定与两套起音表。控制线程按音符 ID 调用 `gh_release_frame` 读取对应音符结束帧，换弓和按键随实际音符时值变化。
- [乐手构建脚本](assets/blender/build_performer.py) 在首次构建或源文件变化后自动生成独立蒙皮和同框预览。用 `-BuildPerformer` 强制重建六套角色包。预览读取成品乐器 GLB，运行时每个乐手实例独享骨架。缺包时只显示对应乐器，声音照常。
- [礼服与蒙皮](assets/blender/performer_tailoring.py) 在建模阶段缝合袖窿、髋部和裤腿，细分后将蒙皮归一到每点最多四根骨骼。织物与发丝使用内嵌切线法线，衣褶遮蔽保存在顶点色。每个席位只实例化一套造型，缺少 `alternate` 时沿用主模型。
- [竖琴动作](desktop/godot/performer_rig.gd) 按补偿输出延迟的采样帧定位。低于 C4 的音由左手处理，其余交给右手。变化音取最近自然弦，超出弦区按边界近似。每手分配至多四指，宽和弦用拇指扩展指距。[琴弦几何](assets/blender/harp_geometry.py) 同时定义 GLB 和锚点。演出视口使用 8× MSAA 与 16× 各向异性过滤，关闭 TAA，替换实体细弦的绘制时用[像素覆盖率](desktop/godot/harp_strings.gdshader)平滑远景。
- [弦乐、长笛与管钟动作](desktop/godot/section_rig.gd) 从各自的 LAB / LIVE 起止帧表直接求姿态。弓毛随弦长和尾针高度定位，长笛头部绕吹口轻摆，管钟按本声部音域映射十根前排音管。按键和弓法为可视化近似。用 [verify-pcm.py](scripts/verify-pcm.py) 的 `compare_cast()` 可逐块比对整首交响曲有无乐手的双声道浮点输出。
- [M3 验收](desktop/godot/tests/verify_m3.gd) 比对每个起音帧和 60 Hz 采样时导入骨骼的指尖位置，覆盖六轮连续采样、两轮逐音定位、暂停、切换与缺包回退。原生 P99 不含显卡或外接声卡的端到端延迟。

在下文的 D 盘 Rust 环境下复现两组试听文件。

```powershell
cargo build --profile live -p ghall-cli
$cli = "$env:CARGO_TARGET_DIR\live\ghall.exe"
$out = 'D:\dev\ghall-renders\m3'
New-Item -ItemType Directory -Path $out -Force | Out-Null
foreach ($mode in 'lab','live') {
    & $cli render examples/recital.ghall --mode $mode --mic mid --wav "$out\recital-$mode.wav"
    & $cli render examples/control_room.ghall --mode $mode --mic near --wav "$out\studio-$mode.wav"
}
```

### 项目与创作

- 大厅支持新建四小节工程、复制、导出，也可选择或拖入 UTF-8 `.ghall`（上限 1 MiB）或一个工程文件夹。导入先由 Rust 校验，只收录清单、乐谱与 JPEG 封面。单文件导入按场馆补封面。导出会在所选目录下建立独立子目录。
- 按 Tab 开工作台。可调节面板宽度，点左侧树查看属性。底部时间线按四小节分页，滚轮浏览声部。镜头、听音、播放头和左右 dBFS 表使用同一个演出会话。切界面保留音频流、播放进度和未提交文本。
- 点“复制给 AI”复制当前文本，在编辑器粘贴改稿后点“校验并应用”。错误定位到行、列及错误码，原演出继续。成功后从新谱开头播放或保持暂停。纯乐谱修改沿用现有场景。撤销和重做处理已应用版本，编辑器另有文本撤销。
- **离开前按 Ctrl+S 保存**。内置示范首次保存会创建本地副本，之后只更新该副本。改动场馆 ID、模型或尺寸时，保存会生成独立工程，需返回大厅再打开。仅应用不会写盘。
- 本地库为 `user://projects`，本机映射到 `D:\dev\ghall-desktop\userdata\projects`。每个工程只有 `manifest.json`、`project.ghall`、`cover.jpg`。文件夹导入会分配新 ID，工程中的外部脚本和模型不会加载。多场馆批处理乐谱在桌面展示首个场馆。

### 可复用内容包

[准备脚本](scripts/stage-desktop.py) 将 [镜头与预览源](assets/catalog) 和现有烘焙缓存组合到 `desktop/godot/content`。两个独奏工程的封面来自 1920×1080 Cycles 静帧，已裁为 1280×720 JPEG。[预览脚本](scripts/make-previews.ps1) 仅在更换画面时按需运行，普通构建复用已有的场馆和乐手缓存。

[管钟、弓弦和长笛脚本](assets/blender/build_orchestra.py) 生成独立 GLB、预览和交响曲封面，缓存于 `D:\dev\ghall-desktop\orchestra`。首次构建或脚本更新时自动运行，需强制重建这三个包时用 `.\scripts\build-desktop.ps1 -BuildOrchestra`。已有场馆光照不变。模型原点为发声点，`anchors.json` 中的 `height_m` 给出离地高度，弓弦席位根据乐谱高度按比例适配。

| 目录 | 运行时数据 |
| --- | --- |
| `venues/{golden_hall_v1,pro_studio_v1}/` | 清单、预览、model.glb、light.exr、cameras.json、calibration.json，大厅另有 instances.json |
| `instruments/concert_harp_v1/`、`mics/mic_xy_v1/` | 清单、预览、model.glb、anchors.json |
| `instruments/{tubular_bells_v1,concert_cello_v1,concert_flute_v1,gamelan_saron_v1,bamboo_jegog_v1,taiko_drum_v1,ceremonial_gong_v1}/` | 清单、预览、model.glb、anchors.json |
| `performers/concert_{harpist,stringist,flutist,percussionist,malletist,conductor}_v1/` | manifest.json、preview.jpg、同名 GLB、anchors.json。指挥以外附带可选的 `_alt.glb` |
| `projects/{vienna_recital,studio_session,abyssal_chimes,air_on_g_transformed,neo_gamelan_ritual}/` | 三文件工程。父级 .gdignore 避免生成封面导入副本 |

清单使用 `schema=1`、`kind`、`id`、`title`、`version` 和 `dependencies`。资产包的 `files` 指定包内文件名，工程另含 `venue`、`track`、`duration_s`。依赖按 `{kind,id,version}` 精确匹配，关联乐谱的 `visual=`。缺包、版本不符或循环依赖时会标注状态，缺失对象显示占位模型。声学继续由乐谱驱动。

[内容提供器](desktop/godot/library/) 分离内置包、本地工程和预留的 Steam 接口。当前不包含 Steamworks SDK 或订阅下载。正式打包时须将被忽略的三文件工程作为原始数据随附。

### 构建与验收细节

- 使用 Godot 4.8 单精度、Rust `x86_64-pc-windows-gnu`、MinGW-w64 UCRT 和 SCons。默认从 `D:\dev\godot`、`mingw64`、`scons-venv` 读取工具。首次缺少绑定时，脚本下载 [godot-cpp 固定版本](https://github.com/godotengine/godot-cpp/commit/7d69bf214ce5f4bd2a75ce9047f606bdd536e679) 到 `D:\dev\godot-cpp`，可通过 `GODOT_CPP_DIR` 指向已有 4.8 源码。仅编译音频桥需要的绑定。
- `D:\dev\ghall-desktop` 存放原生中间文件、Godot 导入缓存、运行数据和演出副本。脚本为 `desktop/godot/.godot`、`desktop/godot/content` 和 `%APPDATA%\Godot\app_userdata\G-Hall` 建立目录联接，遇到已有普通目录会保留数据并停止。两个运行 DLL 位于 `desktop/godot/bin`，均已忽略。
- [资产准备](scripts/stage-desktop.py) 从带 UV2 的桌面 GLB 读取场馆，保留 Web 原始 GLB。Godot 按材质重建 MultiMesh，每把座椅有独立烘焙区域。无头测试核对导入后每个网格的 UV2 纹素坐标和 EXR 校验和。
- [C ABI](native/ghall-gd/ghall.h) 由 Rust 分配并销毁会话。一个控制线程提交定长命令，一个音频消费者调用 `gh_mix`。插件仅从自身目录加载匹配版本的 DLL。`AudioStreamPlayer` 以原速直通 Master，DSP 负责空间化。相同采样率直出，异采样率使用预分配的多相滤波器。暂停保留尾音。
- [无头验收](desktop/godot/tests/verify_m1.gd) 先预热 96 块，再按每场 4,800 块测量原生 `_mix` 的 128 帧 P99，阈值 1.3 ms。另按 60 Hz 模拟镜头位姿更新，每场测 2,250 块含 Godot 包装层的耗时，并用 Dummy 音频线程验证实际播放器、时钟。[M2 验收](desktop/godot/tests/verify_m2.gd) 在隔离临时库验证加载取消、跨场馆释放、三文件读写、双模式、错误定位、撤销及缺包 PCM 对照。无头模式能查摄像机、灯光、实例和材质绑定，不能替代显卡画面、帧率或声卡端到端延迟测试。
- 补充回归可在下文 D 盘 Rust 环境执行 `cargo build --profile live -p ghall-cli`，再运行 `& 'D:\dev\scons-venv\Scripts\python.exe' scripts/verify-pcm.py`。逐样本对比六个固定收音结果和原生 DLL，参考 WAV 只写入 `D:\dev\ghall-renders\m1\desktop-qa`。

### 复现全团造型验收图

先完成桌面构建和导入，再从仓库根目录依次执行。第一条用原生混音器推进《地狱铃声》至第 1,164,000 采样帧，核对 15 个角色的骨架、法线、顶点色与姿态帧。第二条读取同一批 GLB 和骨骼矩阵，以 Cycles 渲染 `D:\dev\tmp\ghall-r20\ensemble.jpg`。这里使用独立的舞台摄影布光，场馆 EXR 保持原样。六张肖像存放于 `D:\dev\ghall-desktop\content\performers\<包 ID>\preview.jpg`。

```powershell
& 'D:\dev\godot\godot_console.exe' --headless --path desktop/godot --script res://tests/capture_ensemble.gd
& 'D:\soft\Steam\steamapps\common\Blender\blender.exe' --background --factory-startup --python-exit-code 1 --python assets/blender/render_ensemble.py
```

### Cycles 烘焙与电影镜头

第一次构建缺少烘焙时会调用 Blender 5.3.1 后台脚本。日常构建复用 `D:\dev\ghall-desktop\cycles` 的场馆 GLB、半浮点 EXR 和校验清单。修改原始建筑、灯位、[材质配置](assets/blender/finishes.json) 或 UV2 排布后，执行第一条命令完整复烘。第二条命令只从导出文件回读贴图做对照。

```powershell
powershell.exe -NoProfile -ExecutionPolicy Bypass -File .\scripts\build-desktop.ps1 -BakeLightmaps
& 'D:\soft\Steam\steamapps\common\Blender\blender.exe' --background --factory-startup --python-exit-code 1 --python assets/blender/bake_cycles.py -- --task proof --width 1280 --samples 24
```

- [烘焙脚本](assets/blender/bake_cycles.py) 使用 RTX 4060 OptiX，支持 `--backend CUDA`、`--room hall|studio` 和 `--task reference|layout|bake|proof|all`。不启用 CPU 混合渲染。参考图在 `D:\dev\tmp\ghall-cycles\hall_cycles.png` 与 `studio_cycles.png`。同目录的 `*_proof.png` 为 Blender 回读 GLB 和 EXR 的对照图。
- [UV2 排布](assets/blender/cycles_atlas.py) 为独立表面预留纹素间距。大厅使用 6144²，录音棚使用 4096²。EXR 记录 72 采样、最多 4 次漫反射反弹的线性照明，排除底色、可移动物体和实时主光。切勿对贴图应用 sRGB、AgX 或自动生成跨图块的 mipmap。
- [空间着色器](desktop/godot/negative.gdshader) 用 UV0 采样材质，UV2 加实例偏移采样光照。主光负责实时阴影，轮廓光仅影响乐器、乐手和麦克风。分区探针提供反射。关闭实时全局补光、SSR、SSIL、Glow 及体积雾。
- [物理相机](desktop/godot/camera_rig.gd) 在机位 2 过渡至 f/8，对焦竖琴，其他机位及运镜保持 f/11。按 [Godot 的曝光归一化公式](https://github.com/godotengine/godot/blob/master/scene/resources/camera_attributes.cpp) 联动 ISO，避免切换镜头时曝光跳变。暗角位于 HUD 下方。

## 网页版项目大厅

以下为 Web 版现场预览。

| 金色大厅 | 专业录音棚 |
| --- | --- |
| ![包厢俯瞰](web/public/assets/hall.jpg) | ![调音台主控位](web/public/assets/studio.jpg) |

## Windows 快速运行网页

在仓库根目录打开 PowerShell。已验证 Node 20.17、pnpm 10.34 和 Vite 6。五个 Rust crate 都只依赖标准库和工作区，前端运行时只依赖 Three.js。以下环境也用于后面的 Rust 命令。

```powershell
$env:RUSTUP_HOME = 'D:\dev\rustup'
$env:CARGO_HOME = 'D:\dev\cargo'
$env:CARGO_TARGET_DIR = 'D:\dev\cargo-target\g-hall'
$env:Path = "$env:CARGO_HOME\bin;$env:Path"
$env:TEMP = 'D:\dev\tmp'
$env:TMP = $env:TEMP

rustup target add wasm32-unknown-unknown
Set-Location web
pnpm install
pnpm run dev
```

打开 [开发版](http://localhost:5173/)，点击播放或拨弦后启用音频。开发和生产构建都会运行 `pnpm run build:wasm`，把 D 盘 `wasm32-unknown-unknown/live/ghall_wasm.wasm` 同步到被 Git 忽略的 `web/public/wasm/`。开发时修改 Rust 后单独运行此脚本，再刷新页面。

在 `web/` 下检查并预览静态版本。

```powershell
pnpm run typecheck
pnpm run build
pnpm run smoke
pnpm run preview
```

打开 [生产预览](http://localhost:4173/)。部署时保留 `web/dist/` 的目录结构。浏览器需要 WebGL2、AudioWorklet 和安全上下文，使用 HTTPS 或本机回环地址。无需 COOP/COEP。直接双击 HTML 无法启动音频模块。

### 从项目到演出

- 在项目大厅点示范、新建项目，或拖入不超过 1 MiB 的 `.ghall`。导入会先通过 Rust 校验。顶栏可切换项目。项目菜单支持复制、导出和管理个人作品。个人版本保存在当前浏览器的当前站点，清除网站数据前请导出备份。
- 点「AI 创作指南」复制提示词与示例。也可以在演出中打开「AI 源码」，复制已应用版本给你常用的 AI，把改写结果粘贴回来并按 Ctrl + Enter。失败会定位到行列并保留原演出，成功时重新准备乐谱。项目源码只在本机处理。编辑内置示范会自动另存个人版本。
- 空格播放或暂停。默认固定机位，选择机位后约 1.5 秒缓动切换。电影运镜提供慢速推轨、弧形升降和导演巡演，随播放推进。H 隐藏或恢复控制条，Esc 退出纯享。系统偏好减少动态效果时，固定机位切换会直接到位。
- 听音默认跟随镜头。独立的 90° XY 立体声接收器跟踪镜头位置、偏航与俯仰。选择 near / mid / far 即可锁定麦克风，让视听角度独立。拍摄视角不改动预设机位或导出的谱面。
- 切至「编排俯视」，拖动乐器或麦克风标签，松开保存 X/Z 坐标。俯视镜头在房间外，跟随状态下保留最后一个室内听音位置。选中麦克风会锁定该机位。多房间共用的对象限定在房间交集内。手动定位会替换该对象的 `key` 轨迹。
- 源码下方展开「专业微调与声场监测」，可改高度、偏航、拨弦参数并查看音量和实际听音坐标。F 单独拨弦。保存两组布局后用 A / B 切换，盲听时 Esc 揭晓。快照仅在本次演出中有效。导出文件包含已应用的更改，未应用的源码草稿不会写入。

### 资产制作与无头检查

仓库包含四份可直接加载的 GLB 和两张实机封面。日常启动无需 Blender。更新模型时在 `web/` 运行以下命令。

```powershell
$env:BLENDER_BIN = 'D:\soft\Steam\steamapps\common\Blender\blender.exe'
pnpm run build:assets
```

[建模脚本](assets/blender/build_assets.py) 使用 Blender 5.3.1 后台模式、固定随机种子与内置 NumPy。导出时统计展开实例后的三角形数，超过预算即失败。单位为米，原点在地面中心，+Y 向上。乐器和麦克风原点分别在发声点和拾音点，默认距底座 1.2 米。大厅舞台高 0.645 米。模型按材质合批。460 把座椅、多层包厢托架、藻井花饰、吊灯和壁灯使用 `EXT_mesh_gpu_instancing`。空间尺寸和材质吸收参数由谱面决定。按真实尺度创作的大厅取材于参考图，细节为程序化设计。

| visual ID | 用途 | 体积 MiB | 展开后三角形数 | 三角形上限 | 绘制批次 |
| --- | --- | ---: | ---: | ---: | ---: |
| golden_hall_v1 | 19.1 × 17.75 × 48.9 m 大厅 | 20.66 | 926,946 | 1,020,000 | 58 |
| pro_studio_v1 | 6 × 3.5 × 8 m 录音棚 | 12.98 | 159,292 | 205,000 | 66 |
| concert_harp_v1 | 音乐会竖琴 | 4.94 | 47,492 | 56,000 | 14 |
| mic_xy_v1 | XY 电容麦与三脚架 | 2.58 | 18,432 | 20,000 | 12 |

表内绘制批次按 GLB 实例化后的网格图元统计，每个图元计一批。运行时视锥剔除、投影、镜面反射和后处理会改变整帧调用数。

[材质烘焙](assets/blender/surfaces.py) 生成木材、金箔、天鹅绒、拉丝金属、皮革和声学织布六组纹理。木纹为 2048×1024，其余为 1024×1024。每组由颜色、切线空间法线及 ORM 贴图组成。ORM 的红绿蓝通道分别编码环境遮蔽、粗糙度和金属度。同一 GLB 的同类材质共享贴图。静态网格在倒角后通过 Blender BVH 烘焙近场遮蔽至顶点色。录音棚屏幕是独立的发光示意图，音频电平请看专业抽屉。

[现场渲染](web/src/cinema.ts) 在装入可移动物件前，从室内采集高动态环境并生成 PMREM。舞台和录音棚地面另有 512×288 的局部平面反射。灯具和舞台使用软边光锥，演出画面先计算高阈值辉光，再经 ACES 和 sRGB 输出。支持半浮点多重采样时优先保留琴弦等亚像素细节，否则使用 FXAA。编排俯视跳过演出后处理。设备缺少浮点颜色附件时使用直接渲染。

可选的 `pnpm run test:cinema` 在独立、静音、使用软件 WebGL 的 Chrome Headless Shell 中检查项目管理、机位、运镜、真实 AudioWorklet 回传、编排回写、导出和降级。先启动生产预览，再在另一个 PowerShell 中沿用 D 盘环境并进入 `web/`。以下路径可按本机安装位置调整。测试工具独立于项目依赖。

```powershell
$env:PLAYWRIGHT_CORE = 'D:\dev\tmp\ghall-qa\node_modules\playwright-core'
$env:CHROME_HEADLESS_SHELL = "$env:LOCALAPPDATA\ms-playwright\chromium_headless_shell-1234\chrome-headless-shell-win64\chrome-headless-shell.exe"
$env:GHALL_PORT = '4173'
pnpm run test:cinema
```

截图保存在 `$env:TEMP\ghall-cinema`。固定机位、运镜、项目首页、编排和 XY 麦克风特写共 14 张，尺寸为 1280×752。`recital-fixed-2.jpg` 和 `control-fixed-0.jpg` 可用于更新项目封面。测试用临时项目把麦克风移到镜头前，原始示例保持不变。此检查不测物理显卡帧率或声卡延迟。

### 实时数据流

1. 主线程只编译一次 WASM。编译 Worker 和 AudioWorklet 各自实例化，拥有独立内存。Worker 用 `compile_project` 解析 UTF-8，将二进制乐谱和独立的视觉 ID 表传给主线程。GLTFLoader 按 ID 从站点内的 `assets/` 加载模型，失败时使用替代几何。解析失败时 `plan_ptr/plan_len` 指向诊断文本。
2. [GHP1](crates/ghall-dsl/src/bank.rs) 按小端存储，48 字节头依次包含魔数、ABI 版本、总字节数、采样率、BPM、小节数、乐谱帧数、含尾音帧数和四张表的行数。随后是房间、机位、乐器、事件。混合乐器计划附加 `INS1` 表，按乐器顺序存放 1 字节模型编号和两个小端 f32 控制值。Live 计划另附 `EXP1` 尾表，写入种子、音符数和逐音的拨弦点偏移、音分和起音张力，纯拨弦 Lab 沿用原二进制。源码与计划各限 1 MiB，实时上限为 16 个房间机位组合、16 件乐器、64 个声部和 64 MiB 传播历史。各机位共用分频延迟线，独立维护传播路径和后期混响。
3. Worklet 将计划复制到 `input_ptr`，调用 `prepare` 后缓存双声道、仪表和反射点视图。每次按实际输出块长处理，超过 2,048 帧时分段。Rust `process` 不分配内存。共用一份干声，每个房间为镜头额外预热一个独立接收器，传播缓冲上限包含这部分开销。计算量随组合数上升。
4. 镜头与拖动消息按对象每 18 ms 合并，快照整组发送。位姿用两路延迟读头交叉淡化约 16–25 ms，房间和机位切换用 25 ms。遥测约 32 Hz，含峰值、RMS、帧位置、演奏状态、异常与削波计数、振动能量，以及每件乐器的声源、接收点和六个反射点。暂停会停住乐谱时钟并释放琴弦，保留自然尾音。
5. `pnpm run smoke` 用 Node 原生 WebAssembly 测试两个实例、跨块循环、声像、射线和内存稳定性，另用模拟端口执行实际 Worklet 适配器。对每份示范项目再执行 300 次听音位置更新与预设锁定，检查位姿、削波、相邻样本变化与非有限数。输出的 P99 是本机 Node 的 128 帧处理耗时，浏览器端到端延迟还取决于调度和声卡。

## 离线渲染和回归测试

回到仓库根目录，沿用上面的 D 盘环境。`cargo test` 默认只跑 DSP、DSL 和 CLI，`--workspace` 会加入 WASM 与桌面 FFI 的回归测试。

```powershell
cargo clippy --workspace --all-targets -- -D warnings
cargo test --workspace
cargo build --profile live -p ghall-cli
$env:Path = "$env:CARGO_TARGET_DIR\live;$env:Path"
ghall check examples/m1.ghall
ghall inspect examples/m1.ghall --json
ghall render examples/m1.ghall --out D:\dev\ghall-renders\m1
ghall measure examples/m1.ghall --json
```

修改配置后直接重新运行 `ghall`。默认输出 48 kHz（由示例指定）、PCM16 立体声，每段 10 秒演奏加 4 秒尾音。相同房间、机位、层和编码的输出会被覆盖。

- `--layer dry|direct|early|late|final` 分别选择琴体干声、直达、六条一阶反射、共享八路 FDN 或三层声场之和。默认为 `final`。
- `--format pcm16|f32` 选择限幅的 PCM16 或保留超出满幅数值的 IEEE Float32。分层和浮点导出附加文件名后缀，例如 `hall-near-late-f32.wav`。
- `check`、`inspect`、`measure` 可加 `--json`。退出码 0 表示成功，2 表示参数或配置错误，3 表示导出失败，4 表示测量未通过。

## 编辑 .ghall v1

从 [examples/m1.ghall](examples/m1.ghall) 开始。UTF-8，每行一个声明，空格分隔字段，`//` 在行首或空白后开始注释。ID 使用 `[a-z][a-z0-9_]{0,31}`。诊断行列从 1 起算，字节区间左闭右开。

- `audio` 支持 44100、48000 Hz。`score` 用四分音符 BPM，PPQ 为 960。每个声部必须逐小节写满拍号规定的时值。
- `C#4:q@0.8` 指带力度的升 C，`Bb3:e` 为降 B，`[C4,E4,G4]:h.` 为附点和弦，`R:q` 为休止符。全、二分、四分、八分、十六分、三十二分依次写成 `w h q e s t`。`~:e` 可跨小节延续同声部上一个单音八分音符的时长，沿用原起音和力度。休止、和弦之后或延音自带力度都会报 `E_NOTE`。
- 房间尺寸按宽、高、深排列，地面中心为原点，单位米，+Y 向上，−Z 向舞台。`rot` 为偏航、俯仰、滚转角度，零朝向 −Z。当前八种乐器均为全指向点源，麦克风支持 `omni`、`cardioid`、`xy`（90°）。
- `mat` 的 `abs` 表示低、中、高频能量吸收系数。`wall` 可由 `left/right/front/back` 分面覆盖。材质是实验假设。可选 `visual` 仅为三维模型 ID。改变它不会改变 GHP1 计划或离线 PCM。
- 在文件中添加 `key near at=3:0 pos=1,1.2,-0.5 rot=-45,0,0` 可让近机位移至右侧。时间为小节号和小节内 tick。初始位姿对应 `1:0`，位置线性插值，方向按四元数最短路径插值。乐器也可使用关键帧。
- `batch` 展开房间与机位的笛卡尔积。基础激励种子只取决于全局种子、乐器、声部和音符信息。上限为 16 件乐器、64 个同时按下的音符，尾音也使用同一声部池。

### 声源型号

每条 `inst` 声明使用 `model` 选择物理模型。保留 `pos`、`rot`、`gain_db`（−60 到 +6）及可选的 `visual`。除拨弦外的七种模型支持 `damp` 0–1 和 `decay_s` 0.05–20 秒。弓弦与吹管松弓、收气后的衰减最长按 3 秒计算。各型号专属参数不可混写。

| model | 参数与范围 | 发声机制 |
| --- | --- | --- |
| `pluck` | `pick` 0.02–0.98，`decay_s`、`damp` 0–0.49 必填 | 拨弦数字波导与音板共振 |
| `bell` | `mallet` 硬度、`inharm` 非谐和度均为 0–1 | 以 prime 为记谱音，hum 低八度，tierce 为小三度，带 quint、nominal 及失谐拍频共 20 个模态 |
| `bowed` | `pressure` 弓压 0–1，`bow` 弓点比例 0.06–0.34 | 两段波导、非线性摩擦和五组琴体共振，Live 引入揉弦、分席弓速与弓压起伏 |
| `flute` | `breath` 气息 0–1，`jet` 喷流周期占比 0.10–0.45 | 喷流与气柱分数延迟、非线性吹口、带限气流噪声 |
| `gamelan` | `mallet` 0–1，`ombak_hz` 0–14 Hz，默认 5.5 Hz | 双铜片各六个模态，记谱音居中，两侧基音相差指定的拍频，音符结束后模拟手触铜片止音 |
| `jegog` | `mallet` 0–1 | 闭端竹管的半周期反相反馈、竹舌四模态和带限橡胶槌冲击 |
| `taiko` | `mallet` 槌硬度、`rim` 鼓边比例均为 0–1 | 重击后张力回落的鼓膜主模态，叠加木桶、鼓边与气腔的十个模态和带限冲击 |
| `gong` | `mallet` 0–1 | 四个中心模态与十六个外缘模态分时建立，八度附近微分裂产生慢拍频，参考[实测振动研究](https://pubmed.ncbi.nlm.nih.gov/20649192/) |

## 如何看测量结果

`ghall-dsl` 生成共享乐谱和各机位计划，`ghall-dsp` 负责逐帧合成与传播，`ghall-cli` 负责 WAV 和测量。峰值、RMS、削波及非有限数统计取自限幅前的完整双声道混音。`pitch_cents` 是拨弦校准，取第一件 `pluck` 的参数，未配置拨弦时使用标准参考拨弦。长笛和弓弦的稳态音准、钟的五个特征模态由[独立声学测试](crates/ghall-dsl/tests/orchestra.rs)验证。

直达声探针按首件乐器和机位的初始位置以全指向拾取，增益为脉冲响应的低频增益。另测 1→2→4 米的衰减。房间测量向声场注入单位脉冲，在独立的后期混响返回上做 1 kHz 倍频带滤波，Schroeder 反向积分后拟合 −5 到 −25 dB，外推 60 dB 衰减时间。Eyring 目标含空气吸收。该结果描述模拟扩散声场，不能替代实厅测量。

验收要求为音准误差 ≤5 音分、直达误差 ≤1 帧、距离翻倍 −6.02±0.2 dB、中频 T20 相对误差 ≤15%，且无削波或非有限输出。
