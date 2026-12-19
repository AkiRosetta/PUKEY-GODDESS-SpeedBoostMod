@echo off
chcp 65001 >nul
setlocal EnableExtensions EnableDelayedExpansion

title 《酒鬼女神的酒诡》动画加速 Mod - 一键安装

set "AUTO_YES=0"
if /I "%~1"=="/y" set "AUTO_YES=1"
if /I "%~1"=="-y" set "AUTO_YES=1"

set "SCRIPT_DIR=%~dp0"
if "!SCRIPT_DIR:~-1!"=="\" set "SCRIPT_DIR=!SCRIPT_DIR:~0,-1!"
set "SRC_BIN=!SCRIPT_DIR!\放入游戏_Binaries_Win64目录"

echo ========================================================
echo   《酒鬼女神的酒诡》动画加速 Mod 一键安装程序
echo ========================================================
echo.

if not exist "!SRC_BIN!\dwmapi.dll" goto :err_missing_src
if not exist "!SRC_BIN!\ue4ss\Mods\SpeedBoostMod\Scripts\main.lua" goto :err_missing_src
if not exist "!SRC_BIN!\ue4ss\Mods\SpeedBoostMod\SpeedPitchDSP.dll" goto :err_missing_src

set "WIN64_DIR="
call :detect_win64 "!SCRIPT_DIR!"
if defined WIN64_DIR goto :found_game

if "!AUTO_YES!"=="1" goto :err_not_found

echo [提示] 未在当前目录或上级目录自动找到游戏主程序。
echo 请确认压缩包已解压到游戏根目录（包含 PUKEY_GODDESS_SHOT_TRICK.exe 的目录），
echo 或者直接将游戏根目录文件夹拖进本窗口后按回车：
echo.
set "USER_INPUT="
set /p "USER_INPUT=请输入或拖入游戏目录路径: "
if not defined USER_INPUT goto :err_not_found
set "USER_INPUT=!USER_INPUT:"=!"
if "!USER_INPUT:~-1!"=="\" set "USER_INPUT=!USER_INPUT:~0,-1!"
call :detect_win64 "!USER_INPUT!"
if not defined WIN64_DIR goto :err_not_found

:found_game
echo [1/4] 已定位游戏目录:
echo       !WIN64_DIR!
echo.

call :check_game_running
if errorlevel 1 goto :err_running

echo [2/4] 检查现有环境...
set "HAS_UE4SS=0"
if exist "!WIN64_DIR!\ue4ss\UE4SS.dll" set "HAS_UE4SS=1"

if "!HAS_UE4SS!"=="0" goto :install_full
goto :install_merge

:install_full
echo       未检测到 UE4SS，将执行完整安装（dwmapi.dll + ue4ss + SpeedBoostMod）。
echo.
echo [3/4] 正在复制 Mod 文件...
copy /Y "!SRC_BIN!\dwmapi.dll" "!WIN64_DIR!\dwmapi.dll" >nul
if errorlevel 1 goto :err_copy

robocopy "!SRC_BIN!\ue4ss" "!WIN64_DIR!\ue4ss" /E /NFL /NDL /NJH /NJS /NC /NS /NP >nul
if errorlevel 8 goto :err_copy

> "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod\.installed_with_ue4ss" echo 1
goto :verify_install

:install_merge
echo       检测到目录中已安装 UE4SS，将保留原有 UE4SS 及其他 Mod 配置，
echo       仅安装/更新 SpeedBoostMod 并自动写入 mods.txt。
echo.
echo [3/4] 正在安装/更新 SpeedBoostMod...

set "KEEP_CFG="
if exist "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod\config.ini" (
    set "KEEP_CFG=!TEMP!\sb_cfg_backup_%RANDOM%.ini"
    copy /Y "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod\config.ini" "!KEEP_CFG!" >nul
)

if not exist "!WIN64_DIR!\dwmapi.dll" (
    copy /Y "!SRC_BIN!\dwmapi.dll" "!WIN64_DIR!\dwmapi.dll" >nul
    if errorlevel 1 goto :err_copy
)

robocopy "!SRC_BIN!\ue4ss\Mods\SpeedBoostMod" "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod" /E /NFL /NDL /NJH /NJS /NC /NS /NP >nul
if errorlevel 8 goto :err_copy

if defined KEEP_CFG (
    if exist "!KEEP_CFG!" (
        copy /Y "!KEEP_CFG!" "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod\config.ini" >nul
        del /F /Q "!KEEP_CFG!" >nul 2>&1
        echo       已保留你原有的 config.ini 个人配置。
    )
)

set "SB_MODS_TXT=!WIN64_DIR!\ue4ss\Mods\mods.txt"
if exist "!SB_MODS_TXT!" goto :patch_mods_txt
copy /Y "!SRC_BIN!\ue4ss\Mods\mods.txt" "!SB_MODS_TXT!" >nul
if errorlevel 1 goto :err_copy
goto :verify_install

:patch_mods_txt
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:SB_MODS_TXT; $lines=[System.IO.File]::ReadAllLines($p,[System.Text.UTF8Encoding]::new($false)); $out=New-Object System.Collections.Generic.List[string]; $inserted=$false; foreach($l in $lines){ if($l -match '^\s*SpeedBoostMod\s*:'){ continue }; if((-not $inserted) -and ($l -match '^\s*Keybinds\s*:')){ $out.Add('SpeedBoostMod : 1'); $inserted=$true }; $out.Add($l) }; if(-not $inserted){ $out.Insert(0,'SpeedBoostMod : 1') }; [System.IO.File]::WriteAllLines($p,$out,[System.Text.UTF8Encoding]::new($false))"
if errorlevel 1 goto :err_mods_txt
goto :verify_install

:verify_install
echo [4/4] 正在核验安装结果...
if not exist "!WIN64_DIR!\dwmapi.dll" goto :err_verify
if not exist "!WIN64_DIR!\ue4ss\UE4SS.dll" goto :err_verify
if not exist "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod\Scripts\main.lua" goto :err_verify
if not exist "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod\SpeedPitchDSP.dll" goto :err_verify
if not exist "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod\config.ini" goto :err_verify

echo.
echo ========================================================
echo   [成功] Mod 安装完成！
echo ========================================================
echo   - 直接从 Steam 正常启动游戏即可生效（默认开启 2.0x）。
echo   - 设置入口：游戏内「设置 - 声音设置」左侧下方。
echo   - 快捷切速：对局中点击画面右上角圆形硬币图标。
echo   - 应急开关：随时按 F8 键一键开/关加速。
echo   - 如需卸载：保留本文件夹，随时双击「一键卸载Mod.bat」即可。
echo ========================================================
echo.
if "!AUTO_YES!"=="0" pause
exit /b 0

:detect_win64
set "CAND_BASE=%~1"
if exist "!CAND_BASE!\PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe" (
    for %%I in ("!CAND_BASE!") do set "WIN64_DIR=%%~fI"
    exit /b 0
)
if exist "!CAND_BASE!\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe" (
    for %%I in ("!CAND_BASE!\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64") do set "WIN64_DIR=%%~fI"
    exit /b 0
)
if exist "!CAND_BASE!\..\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe" (
    for %%I in ("!CAND_BASE!\..\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64") do set "WIN64_DIR=%%~fI"
    exit /b 0
)
if exist "!CAND_BASE!\..\..\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64\PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe" (
    for %%I in ("!CAND_BASE!\..\..\PUKEY_GODDESS_SHOT_TRICK\Binaries\Win64") do set "WIN64_DIR=%%~fI"
    exit /b 0
)
if exist "!CAND_BASE!\..\PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe" (
    for %%I in ("!CAND_BASE!\..") do set "WIN64_DIR=%%~fI"
    exit /b 0
)
exit /b 1

:check_game_running
tasklist /FI "IMAGENAME eq PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe" 2>nul | find /I "PUKEY_GODDESS_SHOT_TRICK-Win64-Shipping.exe" >nul
if not errorlevel 1 exit /b 1
exit /b 0

:err_missing_src
echo [错误] 找不到安装包文件目录：
echo       !SRC_BIN!
echo 请先完整解压整个压缩包，不要只单独复制或运行 .bat 文件！
echo.
if "!AUTO_YES!"=="0" pause
exit /b 1

:err_not_found
echo [错误] 未能定位到《酒鬼女神的酒诡》游戏目录。
echo 请将本压缩包解压到 Steam 游戏根目录下（有 PUKEY_GODDESS_SHOT_TRICK.exe 的目录）后再运行。
echo.
if "!AUTO_YES!"=="0" pause
exit /b 1

:err_running
echo [错误] 检测到游戏正在运行！
echo 请先彻底关闭游戏，再重新运行本安装脚本。
echo.
if "!AUTO_YES!"=="0" pause
exit /b 2

:err_copy
echo [错误] 复制文件失败，可能是文件被杀毒软件拦截或目录无写入权限。
echo 请尝试暂时放行杀毒软件，或右键本脚本「以管理员身份运行」。
echo.
if "!AUTO_YES!"=="0" pause
exit /b 3

:err_mods_txt
echo [错误] 自动更新 mods.txt 失败。
echo 请手动打开 !WIN64_DIR!\ue4ss\Mods\mods.txt，在 Keybinds : 1 上方添加：
echo   SpeedBoostMod : 1
echo.
if "!AUTO_YES!"=="0" pause
exit /b 4

:err_verify
echo [错误] 安装后自检未通过，部分关键文件缺失（可能被安全软件隔离）。
echo 请检查安全软件隔离区后重试。
echo.
if "!AUTO_YES!"=="0" pause
exit /b 5
