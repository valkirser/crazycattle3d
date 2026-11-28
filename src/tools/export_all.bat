@echo off
rem Local export of Web + Windows on Windows.
rem 1) Install the Godot 4.7.x export templates (Editor -> Manage Export Templates)
rem 2) Set GODOT to your Godot exe, e.g.:  set GODOT=C:\Godot\Godot_v4.7.2-stable_win64_console.exe
rem    (use the *_console.exe so that errors are printed)
cd /d "%~dp0\.."
if "%GODOT%"=="" set GODOT=godot
"%GODOT%" --headless --import
"%GODOT%" --headless --import
if not exist build\web mkdir build\web
if not exist build\windows mkdir build\windows
"%GODOT%" --headless --export-release "Web" build/web/index.html
"%GODOT%" --headless --export-release "Windows Desktop" build/windows/CrazyCattle3D.exe
echo.
echo Web build:     build\web\index.html   (serve over HTTPS, e.g. itch.io / GitHub Pages)
echo Windows build: build\windows\         (ship the WHOLE folder: exe + pck + dll)
pause
