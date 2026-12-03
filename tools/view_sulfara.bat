@echo off
rem Оконный просмотр готовой hex-карты в живом бою. Запускать при остановленном сервере ComfyUI (VRAM).
rem По умолчанию sulfara_02; свою карту: view_sulfara.bat --map=sulfara_01
rem Доп. аргументы как есть: --load-secs=20 --rec-delay=6 --rec-secs=2 --rec-fps=4
cd /d "%~dp0.."
set MAPARG=--map=sulfara_02
echo %* | findstr /c:"--map=" >nul && set MAPARG=
"C:\Users\Boot\Tools\Godot\Godot_v4.7.2-stable_win64_console.exe" --path "%~dp0.." -- --stress-models=200 --stress-type=iron_infantry --stress-enemy=150 --stress-live %MAPARG% --debug-dist=45 %*
