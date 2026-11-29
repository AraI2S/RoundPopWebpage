RoundCheckWebpage v3.0.0 | 2026-11-29
Windows 10 1703+ / Windows 11；系统自带 Windows PowerShell 5.1
绿色、开源、MIT；无需安装、无需管理员权限、无需 Excel、无需 AHK；无预编译 EXE/DLL。

一、快速开始

1. 如果旧版在运行，建议先从旧版托盘退出；解压完整 ZIP 到个人可写文件夹。
2. 用记事本编辑 Main.cmd 同目录的 Configuration.json，保存为 UTF-8。
3. 双击 Main.cmd。启动器可能短暂闪现命令窗口，正常常驻时仅显示托盘图标（可能位于隐藏图标区）。
4. 修改配置后，右键托盘选择「重新读取 Configuration.json」。保存文件本身不会自动生效。
5. 退出请使用托盘菜单。关闭浏览器不等于退出程序。

本包的初始配置根据本次上传的 Configuration.xlsx 与最新 v2.0.0 Configuration.txt 合成：
- 两个网址的周期分别为 120、60 分钟；URL 按 Excel 原顺序保留，仅补全 https://。
- OpenOnStart=true，沿用 v2.0.0 实际配置。
- IdleMinutes=5，是本次新设的可修改默认值。
- 第一条 URL 包含 showDate=2026-11-27；按原始数据保留，若要查询其它日期请自行更改。
- Excel、旧 TXT、原 AHK、v1 和此次上传的完整 v2 ZIP 逐字节归档在 Legacy/。
- 新版仅以 Configuration.json 为实时配置源。Legacy/Configuration.xlsx 是原始数据备份，不需要 Excel 运行，也不需要同步维护两份配置。

二、Configuration.json

{
  "OpenOnStart": true,
  "IdleMinutes": 5,
  "Pages": [
    { "PeriodMinutes": 120, "URL": "https://example.com/a" },
    { "PeriodMinutes": 60,  "URL": "https://example.com/b" },
    { "PeriodMinutes": 0,   "URL": "https://example.com/c" }
  ]
}

OpenOnStart：true（默认）使所有启用网页在启动时到期，只有确认用户活动时才发送打开请求；若用户空闲、锁屏或桌面不可用则 Hold On，回来后各打开一次。false 则从启动时间开始等待各自完整周期。
IdleMinutes：0—43200 的整数分钟；默认 5。连续无输入达到阈值后，自动打开被拦截。0 禁用普通空闲阈值；锁屏、安全桌面、断开会话以及检测到的无新输入系统唤醒仍然拦截。
Pages：网页数组（必须提供，可为空 []），每条独立计时。
PeriodMinutes：0—43200（30天）的整数分钟。0、null、空字符串 ""、缺少字段均为禁用；数字字符串如 "60" 也接受。空数组或所有行禁用均为合法配置，程序继续常驻等待修改。
URL：启用行必须为有效 HTTP(S) URL。普通裸域名如 www.example.com 自动补 https://，推荐直接使用完整地址。禁用行可保留空字符串或尚未填好的网址。其它协议不可执行。重复 URL 每条独立计时，保留原版允许重复的语义。

JSON 文件规则：使用英文双引号，布尔值 true/false 不加引号；数字建议不加引号；每条记录之间加逗号，最后一条后不要加逗号。网址中的 &、?、=、# 无需额外转义。不要在 JSON 中添加注释。未知字段、非法周期、无效启用网址、JSON 格式错误均拒绝加载。配置内容不会自动执行为代码。

三、自动休眠、各网页独立计时

例如 A=120 分钟、B=60 分钟，12:00 启动并打开两个网页；12:20 离开，12:25 后进入自动休眠。13:00 B 到期但不打开。若 13:30 回来，B 立即打开一次，新的下一次为 14:30；A 仍保持原定 14:00。若 15:30 才回来，A、B 各打开一次，下一次分别约 17:30、16:30。不会积累历史轮次。实际间隔从各网页提交打开请求完成时计算。

内部机制：每条启用记录只有一个到期时间，过期即代表最多一个待执行任务。空闲时到期时间原样保留；返回后仅提交到期记录，并逐条重新计算下一次。WinForms Timer 每 500ms 检查一次，浏览器响应或机器忙碌可能造成延迟。禁用条目始终无到期任务。

活动检测：GetLastInputInfo 获取当前交互会话最后一次输入的系统计时戳；不安装键鼠钩子、不记录键位、文本、鼠标坐标或其它输入内容。GetTickCount64 计时包括 Windows 睡眠/休眠时长，且不受改时间影响。结合 QueryUnbiasedInterruptTime 识别睡眠间隙：观测到超过 1 秒的休眠差且没有与唤醒时间吻合的新输入时继续等待输入。通过 WTS 会话连接状态、OpenInputDesktop 和桌面名称确认正常交互桌面；锁屏、UAC 安全桌面、断开的远程会话及无法确认的桌面均禁止自动打开。短暂进入安全桌面也会暂缓。

局限：输入活动只能近似判断人的在场状态；阅读、观影、长时间静止可能被视为空闲；鼠标抖动器、部分软件注入的输入可能被视为用户回来。未进入空闲阈值之前仍会正常执行，因此阈值越短越早抑制离开后的任务。检测针对当前 Windows 会话，不是摄像头或人体传感器。自动休眠不使系统睡眠、不阻止已有后台任务、不唤醒电脑。系统已睡眠时程序停止执行，到唤醒后才计算；普通桌面下长时间空闲将等待输入。系统 API 的异常或不支持场景可能导致保守等待。无法完全消除状态采样与打开请求之间的极短竞态。

四、托盘操作

「状态」显示运行中/自动休眠/桌面不可用/活动状态未知/手动暂停、启用数量和到期数量。菜单「各网页计时状态」打开时显示每条网页剩余分钟、待打开或禁用（近似到分钟，重新展开刷新）。自动休眠与手动暂停是独立状态；信息图标用于等待，警告图标用于手动暂停。
「立即打开全部启用网址」或双击图标：手动向浏览器发送所有启用 URL，包含未到期项；重新起算；允许在手动暂停时使用。两次手动触发间隔不足 2 秒会忽略后者。自动执行与手动执行可能恰好相邻，显式手动打开仍然按要求执行。
「暂停定时打开」：禁止自动打开，输入恢复也不会取消手动暂停。
「恢复定时打开」：保留 v2 手动恢复语义，所有启用网址从此时开始等待完整周期，不补开手动暂停期间的历史任务。若当前没有活动，仍然遵循自动休眠规则。
「重新读取 Configuration.json」：先完整验证文件，再创建新调度计划。URL 与周期均不变的条目保留旧到期时间（包括已经到期的任务）；重新排序不会改变唯一 URL 的计时；新建、周期变更或重新启用的条目从重载时刻开始完整倒计时，禁用或删除取消任务。重复 URL 按同 URL 的出现顺序匹配；改变重复行的相对顺序可能改变匹配。重载不重新执行 OpenOnStart；已到期且未变化的条目仍按正常调度执行。失败则保留此前有效配置与所有计时，写日志并尝试托盘提示。
「用记事本编辑 Configuration.json」：打开配置；保存后手动重载。
「退出 RoundCheckWebpage」：停止定时器、移除托盘图标、释放资源。无热键。

五、升级与迁移

建议使用单独目录解压新版本，退出旧版后再运行；回退时退出新版，解压 Legacy/ 中相应 ZIP 后运行。不同文件夹的副本可并行运行；若不希望重复打开网页，请仅运行一个副本。
同目录 v2/v3 沿用相同文件名及 Mutex/EventWaitHandle 标识；新实例验证配置及编译 C# 源码后请求旧实例退出，最多等待 8 秒，接管后按 OpenOnStart 重新开始。若同目录有 v1，尝试发送原有退出事件。旧 AHK 或其它目录实例需要手动退出。运行中重载不创建新进程。
旧配置自动迁移：只有缺少 Configuration.json 且同目录存在 Configuration.txt（优先）或 Config.ini 时，才创建 JSON。v2 全局周期复制到每条启用网址，行首 # 或 ; 注释中的独立 HTTP(S) URL 转为 0；v1 固定 Url1/Url2 及 Enabled 开关同理。保留 OpenOnStart，IdleMinutes 默认 5，旧文件原样保留，不覆盖现有 JSON。若要迁移其它 v2 自定义配置，先备份并移走当前 JSON，再把相应 TXT 放到 Main.cmd 同目录，重新启动；本包已根据 Excel 准备 JSON，通常无需迁移。

六、技术与故障反馈

Main.cmd 通过系统 PowerShell 5.1 执行 Start-Background.ps1；使用 ProcessStartInfo.UseShellExecute=false 和 CreateNoWindow=true 创建后台子进程。启动器检查依赖文件并使用 PS 5.1 Parser 检查运行脚本语法。主脚本在创建 WinForms 前启用 Per-Monitor V2 DPI，失败时尝试线程级 DPI 设置；状态异常会显示提示。
Scheduler.cs 和 WindowsActivity.cs 使用 C# 兼容语法，由 Add-Type 在内存中编译；纯调度和 Windows 活动探测分离，易于测试。没有预编译 EXE、DLL；不需要第三方 PowerShell 模块。Settings.ps1 负责配置读取和迁移。系统的默认浏览器通过 Windows Shell 打开 URL；程序不刷新既有标签、不监控库存、不自动购票、不验证浏览器是否成功加载网页。提交失败会记录错误并提示；仍按正常周期重新起算，防止每 500ms 连续失败重试。若错误通知被系统隐藏，查看 _Logs/error.log。
不修改系统全局执行策略；启动进程使用 -ExecutionPolicy Bypass，仍受组织策略和安全软件限制。日志目录需可写。启动时短暂命令窗口、配置编辑器和错误对话框不属于常驻界面。不开机自启；需要可自行在用户启动文件夹添加 Main.cmd 快捷方式。

七、Windows 验收（本次交付环境不是 Windows，以下尚未运行）

先双击 Test.cmd：它以 Windows PowerShell 5.1 解析源码，实际编译 Scheduler.cs/WindowsActivity.cs，运行调度、活动状态、JSON 解析、旧配置迁移等断言。只使用测试数据和独立临时目录，不打开网页，不修改真实配置。最后打印当前桌面活动探测结果及退出码。出现 FAIL/异常请保存输出。Test.cmd 为显式测试入口，保留窗口以便查看结果；Main.cmd 常驻运行无控制台。

[ ] 01. 解压到中文、含空格目录；双击 Test.cmd，确认断言通过及 native probe 在普通桌面显示合理状态。
[ ] 02. 退出旧版，双击 Main.cmd；只留下托盘图标，正常桌面上默认打开实际两条 URL，查询参数完整；第一条可能因原 showDate 已过期而无法显示当前排期。
[ ] 03. 备份 Configuration.json，用两个 example.com 测试地址设置周期 2 和 1 分钟、IdleMinutes=1、OpenOnStart=true。持续使用电脑至少 3 分钟，确认短周期每分钟、长周期每两分钟执行；观察各网页计时状态。
[ ] 04. OpenOnStart=false 时重启，确认先等待各自完整周期；改回 true 重启才立即打开。
[ ] 05. 建议测试 IdleMinutes=1，两个周期分别 2 和 5 分钟。开启后马上离开约 4 分钟，无任何键鼠输入；返回时仅 2 分钟的网页打开一次（5 分钟网页未到期，保留原时间）。再测离开 12 分钟，返回两条各一次，无历史轮次。
[ ] 06. 锁屏超过两条周期，确认解锁回桌面后最多各打开一次。锁屏期间的键鼠动作不应触发。注意浏览器标签计数；若解锁瞬间未触发，移动鼠标确认。
[ ] 07. 睡眠超过周期，若能通过系统设置/任务自然唤醒且不操作，确认无新标签；开始操作后到期网页各打开一次。若只能手动唤醒，检查唤醒后无历史轮次。
[ ] 08. 手动暂停超过周期，返回时也不自动打开；暂停期间手动打开有效；恢复从当前时刻完整计时，不补开。
[ ] 09. 将任一网页周期改为 0、null、""，重载后均不再执行；手动打开也跳过；全部禁用或 Pages=[] 仍常驻。重新启用后等待完整周期。
[ ] 10. 更改单条周期并重载：未变网页剩余时间保留；重排序也应保留。新网页等待完整周期；重载不执行启动策略。
[ ] 11. 故意写坏 JSON、使用负周期/非法协议/未知字段、删除配置再重载，应报错且保持之前有效计时。恢复文件并重载。错误日志检查。
[ ] 12. 连续启动同目录 Main.cmd，确认仅剩一个该目录常驻实例；无效配置的重复启动不关闭正在正常运行的实例。若同目录 v2 仍运行，确认接管；另目录请手动退出。
[ ] 13. 备份移走 JSON，把旧 Configuration.txt 放在同目录，重启确认自动迁移；旧文件不修改。恢复本包 JSON。
[ ] 14. 在 Windows Terminal 为默认终端、4K 显示屏 150/200/250% 缩放及多屏环境验证托盘菜单清晰度；确认无常驻命令窗口。
[ ] 15. 验收后恢复正式 JSON，确认真实网页周期 120/60 分钟、IdleMinutes=5（或自选）、OpenOnStart=true；退出托盘后无后续自动打开。

八、文件清单及历史

Main.cmd / Start-Background.ps1：启动入口与后台启动器。
RoundCheckWebpage.ps1：WinForms 托盘、单实例、调度驱动、错误处理。
Settings.ps1：配置、校验、自动迁移。
Scheduler.cs：独立页面调度与输入时间状态机（纯逻辑）。
WindowsActivity.cs：Win32 活动/桌面探测。
Configuration.json：唯一实时配置。
Test.cmd / Test.ps1：自动测试入口（Windows 实机运行）。
README.txt / LICENSE.txt / .gitignore：说明、MIT、日志忽略。
Legacy/：本次上传 Excel/TXT/v2 ZIP、此前 AHK/v1 ZIP 原样备份。

AHK 原版：AHK v2 定时打开猫眼，实际 30 分钟，启动立即执行，单实例；无自定义热键。
v1.0.0（2026-11-18）：PowerShell 5.1 重构、托盘、两网址配置、后台启动、DPI、单实例和错误处理。
v2.0.0（2026-11-18）：更名 RoundCheckWebpage；Configuration.txt 任意 URL，统一周期，配置重载与迁移。
v3.0.0（2026-11-29）：JSON 全局/独立记录；每网页独立周期及 0/空禁用；空闲、锁屏和系统睡眠延迟执行；每网页保留单个过期任务，返回重计时；独立热重载；补充自动测试。

九、技术参考（Microsoft Learn）
GetLastInputInfo: https://learn.microsoft.com/en-us/windows/win32/api/winuser/nf-winuser-getlastinputinfo
Windows Time: https://learn.microsoft.com/en-us/windows/win32/sysinfo/windows-time
Desktops: https://learn.microsoft.com/en-us/windows/win32/winstation/desktops
WTSQuerySessionInformation: https://learn.microsoft.com/en-us/windows/win32/api/wtsapi32/nf-wtsapi32-wtsquerysessioninformationw
Add-Type (Windows PowerShell 5.1): https://learn.microsoft.com/en-us/powershell/module/microsoft.powershell.utility/add-type?view=powershell-5.1
