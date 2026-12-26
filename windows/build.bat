@echo off
rem Builds windows\build\Purrsuit.exe. Needs the free Build Tools for Visual Studio,
rem with the "Desktop development with C++" workload:
rem https://visualstudio.microsoft.com/visual-cpp-build-tools/
setlocal
cd /d "%~dp0"

if "%VSCMD_ARG_TGT_ARCH%"=="x64" goto build
set "finder=%ProgramFiles(x86)%\Microsoft Visual Studio\Installer\vswhere.exe"
if not exist "%finder%" goto missing
set "studio="
for /f "usebackq delims=" %%i in (`"%finder%" -latest -products * -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath`) do set "studio=%%i"
if not defined studio goto missing
call "%studio%\VC\Auxiliary\Build\vcvars64.bat" >nul || exit /b 1

:build
if not exist build mkdir build
cl /nologo /std:c++17 /O2 /EHsc /D_CRT_SECURE_NO_WARNINGS /Fobuild\ /Febuild\CompileShader.exe CompileShader.cpp /link d3dcompiler.lib || exit /b 1
build\CompileShader Cat.hlsl catVertex vs_4_0 shaders\CatVertex.cso || exit /b 1
build\CompileShader Cat.hlsl catFragment ps_4_0 shaders\CatPixel.cso || exit /b 1
build\CompileShader Cat.hlsl stretchVertex vs_4_0 shaders\StretchVertex.cso || exit /b 1
build\CompileShader Cat.hlsl stretchFragment ps_4_0 shaders\StretchPixel.cso || exit /b 1
rc /nologo /fo build\Purrsuit.res Purrsuit.rc || exit /b 1
cl /nologo /std:c++17 /O2 /W3 /EHsc /MT /DUNICODE /DNOMINMAX /DWIN32_LEAN_AND_MEAN /D_CRT_SECURE_NO_WARNINGS /Fobuild\ /Febuild\Purrsuit.exe main.cpp build\Purrsuit.res ^
  /link /SUBSYSTEM:WINDOWS /MANIFEST:NO d3d11.lib dxgi.lib dwmapi.lib shell32.lib shcore.lib advapi32.lib gdi32.lib user32.lib comctl32.lib ole32.lib || exit /b 1
echo Built windows\build\Purrsuit.exe
exit /b 0

:missing
echo The C++ Build Tools were not found. Get them, free, from
echo https://visualstudio.microsoft.com/visual-cpp-build-tools/
echo and choose "Desktop development with C++".
exit /b 1
