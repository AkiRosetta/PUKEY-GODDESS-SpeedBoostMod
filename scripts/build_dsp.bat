@echo off
chcp 65001 >nul
setlocal EnableExtensions EnableDelayedExpansion

set "ROOT_DIR=%~dp0.."
for %%I in ("!ROOT_DIR!") do set "ROOT_DIR=%%~fI"

set "VSWHERE=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "!VSWHERE!" (
    echo [Error] vswhere.exe not found. Please install Visual Studio 2022 or Build Tools for Visual Studio.
    exit /b 1
)

set "VS_PATH="
for /f "usebackq delims=" %%P in (`"!VSWHERE!" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do (
    set "VS_PATH=%%P"
)
if not defined VS_PATH (
    echo [Error] MSVC x64 C++ build tools not found.
    exit /b 1
)

set "VCVARS=!VS_PATH!\VC\Auxiliary\Build\vcvars64.bat"
if not exist "!VCVARS!" (
    echo [Error] vcvars64.bat not found at !VCVARS!
    exit /b 1
)

set "SRC=!ROOT_DIR!\src\SpeedPitchDSP.cpp"
set "OUT_DLL=!ROOT_DIR!\Mod\SpeedBoostMod\SpeedPitchDSP.dll"
set "BUILD_TMP=!ROOT_DIR!\build_tmp"
if not exist "!BUILD_TMP!" mkdir "!BUILD_TMP!"

call "!VCVARS!" >nul
cl /nologo /O2 /MT /std:c++17 /W4 /WX /EHsc /LD "!SRC!" /Fo:"!BUILD_TMP!\SpeedPitchDSP.obj" /Fe:"!OUT_DLL!" /link /IMPLIB:"!BUILD_TMP!\SpeedPitchDSP.lib"
if errorlevel 1 (
    echo [Error] Build failed.
    exit /b 1
)

rmdir /S /Q "!BUILD_TMP!" >nul 2>&1
echo [OK] Built !OUT_DLL!
exit /b 0
