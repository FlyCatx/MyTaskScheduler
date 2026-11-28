# 品牌资源与兼容标识

> 版本：1.0.0 · 2026-11-09
> 正式名称：**并行谱**（不扩写全称）
> 资产：`assets/brand/并行谱.svg`（母版）、`flutter_app/windows/runner/resources/app_icon.ico`（实际编译使用，等同于 `assets/brand/并行谱.ico`）

## 1. 资产身份

| 资产 | 路径 | SHA-256 | 说明 |
|---|---|---|---|
| 矢量母版 | `assets/brand/并行谱.svg` | `4eff0309f29a46c238f5388e6857610f5b83e988cb5218032b1adf8364c03932` | 64×64、三色图形；原字节，不重绘/转码 |
| 正式 ICO | `assets/brand/并行谱.ico` | `e16c63d48a98be8ddd278f2f08438de645ea9cffd9f5909c52b69f6ec5033162` | 10 档：16/20/24/32/40/48/64/96/128/256 |
| 编译使用 | `flutter_app/windows/runner/resources/app_icon.ico` | 同上（逐字节一致） | Flutter runner 与旧 Win32 入口共用；后者由 CMake `configure_file` 写入 rc |

## 2. 当前用户可见品牌 → 「并行谱」

| 位置 | 实现 | 消费者/证据 |
|---|---|---|
| 应用内品牌常量 | `flutter_app/lib/src/app_info.dart` `kAppName = '并行谱'` | MaterialApp 标题、关于页、诊断、版权、设置窗口版本行 |
| Flutter 窗口标题（3 个入口：正常/加载/失败） | `lib/src/app/bootstrap.dart` `title: kAppName` | 任务栏、Alt-Tab |
| 标题栏「应用 → 关于并行谱」 | `lib/src/ui/title_bar.dart` | 菜单 |
| 关于页 | `lib/src/ui/settings/settings_about_page.dart`（复用 `kAppName`） | 版本、诊断标题、许可证、版权 |
| 分析完成/失败系统通知标题 | `lib/src/ui/app_shell.dart` `'$kAppName · ...'` | Windows 通知 |
| 会话历史 Markdown 标题 / 默认导出文件名 | `lib/src/state/app_controller.dart`、`lib/src/ui/app_shell.dart` | 导出文件 |
| 备份导入错误、实例只读提示 | `backup_service.dart`、`execution_store.dart`、`schedule_store.dart` | 用户提示 |
| 默认备份文件名 | `settings_storage_page.dart` `并行谱-backup-YYYYMMDD-HHmm.json` | 新建议名；读取既有备份按 kind/协议兼容 |
| Flutter Windows runner 窗口标题 | `flutter_app/windows/runner/main.cpp`（以 `/utf-8` 编译） | Win32 标题、任务栏 |
| EXE 文件属性 FileDescription / ProductName | `flutter_app/windows/runner/Runner.rc` | 资源管理器属性 |
| 旧 Win32 窗口标题、6 处 MessageBox 标题 | `src/gui_win32.c` | 旧入口可见窗口/对话框 |
| 旧 Win32 图标资源（大/小图标） | `src/gui_win32.c` 加载 `TS_IDI_APP_ICON(101)`；`src/app/app_res.rc.in` 编入 ICO | 窗口、任务栏、EXE 属性 |
| 旧入口 EXE 文件属性 | `src/app/app_res.rc.in` FileDescription/ProductName=并行谱，FileVersion 1.0.0 | 资源管理器属性 |
| 开始菜单快捷方式 | `src/bridge/ts_toast.cpp` `并行谱.lnk`、描述「并行谱」；旧 `TaskScheduler.lnk` 先按目标路径、再按 AUMID（`TaskScheduler.Desktop`）判定归属，新链接成功后删除 | 开始菜单 |
| 托盘气泡提示/窗口名 | `src/bridge/ts_bridge.c` `szTip=并行谱`；图标优先取主 EXE 的 101 资源 | 系统通知 |
| 凭据管理器备注 | `src/platform/credential.c` Comment「并行谱 模型 API Key」（目标名前缀不变） | Windows 凭据管理器 |
| TXT 导出标题 / JSON producer | `src/domain/export/export.c`、`export_json.c` | 导出文件 |
| 发行目录 / ZIP / VERSION.txt | `scripts/make_flutter_release.ps1`：`并行谱-<version>-win64-x64`（脚本 ASCII，品牌由码点构造） | dist 交付件 |

## 3. 兼容所需的技术标识（有意保留）

| 标识 | 位置 | 保留理由 |
|---|---|---|
| `taskscheduler.exe` / `BINARY_NAME=taskscheduler` / `project(taskscheduler)` | runner、Flutter CMake | 旧快捷方式、进程发现、升级路径、既有脚本依赖 |
| `TaskScheduler.exe`（旧 Win32 目标） | 根 CMakeLists | 旧入口与回归对照 |
| `InternalName`/`OriginalFilename` = taskscheduler | Runner.rc、app_res.rc.in | 文件身份与既有发行件一致 |
| AUMID `TaskScheduler.Desktop` | `runner/main.cpp`、`execution_notification.dart`、`native_gateway.dart`、`ts_bridge.h` | 系统通知归属；改值会与旧安装/快捷方式身份不一致 |
| 激活协议 `taskscheduler://`、管道/互斥量 `TaskScheduler.Activation*`、待处理文件 `%LOCALAPPDATA%\TaskScheduler` | `main.cpp`、`ts_activation.*`、`ts_toast.cpp` | 旧安装与新进程互通；协议/管道名是契约 |
| `TaskSchedulerData`、`TaskSchedulerFlutter`、`.taskscheduler` | `storage_root.dart`、`session_store.dart`、`storage_migration.dart`、`settings_storage_page.dart` | 已落盘用户数据位置；设置页会如实显示磁盘路径 |
| 重名数据目录 `TaskSchedulerData`（可移植模式） | `bootstrap.dart` 警告、打包说明 | 技术目录名，用户可见但属于真实路径 |
| 备份 kind `taskscheduler-backup` | `backup_service.dart` | 既有备份文件协议 |
| 凭据目标 `TaskScheduler/model/...` 与旧目标回退 | `credential.*` | Windows 凭据管理器条目互通 |
| MethodChannel `taskscheduler/window` | runner、`desktop_window.dart` | runner 与 Dart 通信协议 |
| Dart 包名 `taskscheduler_flutter`、导入路径 | `pubspec.yaml`、全部 `package:taskscheduler_flutter/...` | 兼容成本高且非用户可见，优先改私有实现 |
| `CompanyName=com.taskscheduler`、`LegalCopyright` | Runner.rc、app_res.rc.in | 真实权利/来源信息，保留 |
| `User-Agent: TaskScheduler/1.0` | `src/domain/analysis/model.c` | 网络侧技术身份，非用户可见；避免改变服务端识别 |
| URL 协议注册说明 `URL:TaskScheduler Protocol` | `ts_toast.cpp` | 注册表内部描述，协议键名不变 |
