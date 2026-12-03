@echo off
rem Запуск внешнего редактора баланса/уровней (отдельный процесс Godot, не игровой билд)
start "" "C:\Users\Boot\Tools\Godot\Godot_v4.7.2-stable_win64_console.exe" --path "%~dp0." "res://tools/level_editor/editor.tscn"
