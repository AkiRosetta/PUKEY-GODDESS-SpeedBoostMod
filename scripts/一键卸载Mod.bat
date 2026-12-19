@echo off
chcp 65001 >nul
setlocal EnableExtensions EnableDelayedExpansion

title 《酒鬼女神的酒诡》动画加速 Mod - 一键卸载

set "AUTO_YES=0"
if /I "%~1"=="/y" set "AUTO_YES=1"
if /I "%~1"=="-y" set "AUTO_YES=1"

set "SCRIPT_DIR=%~dp0"
if "!SCRIPT_DIR:~-1!"=="\" set "SCRIPT_DIR=!SCRIPT_DIR:~0,-1!"

echo ========================================================
echo   《酒鬼女神的酒诡》动画加速 Mod 一键卸载程序
echo ========================================================
echo.

set "WIN64_DIR="
call :detect_win64 "!SCRIPT_DIR!"
if defined WIN64_DIR goto :found_game

if "!AUTO_YES!"=="1" goto :err_not_found

echo [提示] 未在当前目录或上级目录自动找到游戏主程序。
echo 请将本脚本放在游戏根目录或其子目录中运行，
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
echo [1/3] 已定位游戏目录:
echo       !WIN64_DIR!
echo.

call :check_game_running
if errorlevel 1 goto :err_running

set "HAS_ANY=0"
if exist "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod" set "HAS_ANY=1"
if exist "!WIN64_DIR!\dwmapi.dll" set "HAS_ANY=1"
if exist "!WIN64_DIR!\ue4ss" set "HAS_ANY=1"

if "!HAS_ANY!"=="0" (
    echo [提示] 当前游戏目录未检测到已安装的 Mod，游戏已是原版状态。
    echo.
    if "!AUTO_YES!"=="0" pause
    exit /b 0
)

set "REMOVE_FULL_UE4SS=1"
set "OTHER_MODS="
if exist "!WIN64_DIR!\ue4ss\Mods" (
    for /D %%D in ("!WIN64_DIR!\ue4ss\Mods\*") do (
        set "MNAME=%%~nxD"
        set "IS_BUILTIN=0"
        if /I "!MNAME!"=="SpeedBoostMod" set "IS_BUILTIN=1"
        if /I "!MNAME!"=="Keybinds" set "IS_BUILTIN=1"
        if /I "!MNAME!"=="shared" set "IS_BUILTIN=1"
        if "!IS_BUILTIN!"=="0" (
            set "OTHER_MODS=!OTHER_MODS! !MNAME!"
        )
    )
)

if defined OTHER_MODS set "REMOVE_FULL_UE4SS=0"

echo [2/3] 卸载方案检测结果：
if "!REMOVE_FULL_UE4SS!"=="1" (
    echo       模式：完整卸载（将删除 dwmapi.dll 与整个 ue4ss 文件夹，完全还原游戏）
    echo       不会触碰游戏原文件或任何存档。
) else (
    echo       检测到其他 UE4SS Mod 目录：!OTHER_MODS!
    echo       模式：安全保留 UE4SS 与其他 Mod，仅卸载 SpeedBoostMod 并清理 mods.txt。
)
echo.

if "!AUTO_YES!"=="1" goto :do_uninstall
set "CONFIRM="
set /p "CONFIRM=确认继续卸载吗？输入 Y 并按回车确认（直接回车取消）: "
if /I not "!CONFIRM!"=="Y" (
    echo.
    echo 已取消卸载，未做任何改动。
    echo.
    pause
    exit /b 0
)

:do_uninstall
echo.
echo [3/3] 正在卸载...

if "!REMOVE_FULL_UE4SS!"=="1" goto :uninstall_full
goto :uninstall_only_mod

:uninstall_full
if exist "!WIN64_DIR!\dwmapi.dll" (
    del /F /Q "!WIN64_DIR!\dwmapi.dll"
    if exist "!WIN64_DIR!\dwmapi.dll" goto :err_delete
)
if exist "!WIN64_DIR!\ue4ss" (
    rmdir /S /Q "!WIN64_DIR!\ue4ss"
    if exist "!WIN64_DIR!\ue4ss" goto :err_delete
)
goto :uninstall_done

:uninstall_only_mod
if exist "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod" (
    rmdir /S /Q "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod"
    if exist "!WIN64_DIR!\ue4ss\Mods\SpeedBoostMod" goto :err_delete
)
set "SB_MODS_TXT=!WIN64_DIR!\ue4ss\Mods\mods.txt"
if not exist "!SB_MODS_TXT!" goto :uninstall_done
powershell -NoProfile -ExecutionPolicy Bypass -Command "$p=$env:SB_MODS_TXT; $lines=[System.IO.File]::ReadAllLines($p,[System.Text.UTF8Encoding]::new($false)); $out=$lines | Where-Object { $_ -notmatch '^\s*SpeedBoostMod\s*:' }; [System.IO.File]::WriteAllLines($p,$out,[System.Text.UTF8Encoding]::new($false))"
goto :uninstall_done

:uninstall_done
echo.
echo ========================================================
echo   [成功] Mod 已干净卸载！
echo ========================================================
if "!REMOVE_FULL_UE4SS!"=="1" (
    echo   游戏已完全恢复为原版状态，存档不受任何影响。
) else (
    echo   SpeedBoostMod 已移除，你原本的 UE4SS 与其他 Mod 均已保留。
)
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

:err_not_found
echo [错误] 未能定位到《酒鬼女神的酒诡》游戏目录。
echo 请将本脚本放在游戏根目录或其子目录中再运行。
echo.
if "!AUTO_YES!"=="0" pause
exit /b 1

:err_running
echo [错误] 检测到游戏正在运行！
echo 请先彻底关闭游戏，再重新运行本卸载脚本。
echo.
if "!AUTO_YES!"=="0" pause
exit /b 2

:err_delete
echo [错误] 部分文件删除失败，可能仍被游戏进程或安全软件占用。
echo 请确认游戏已彻底关闭后，右键本脚本「以管理员身份运行」重试。
echo.
if "!AUTO_YES!"=="0" pause
exit /b 3
