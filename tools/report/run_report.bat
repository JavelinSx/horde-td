@echo off
rem T3: батч-прогоны баланса + self-contained HTML-отчёт (headless, не игровой билд).
rem Использование: run_report.bat [число_сидов] [базовый_сид]   (по умолчанию 6 1000)
rem Результат: tools\out\runs.jsonl + tools\out\report.html
setlocal
set "GODOT=C:\Users\Boot\Tools\Godot\Godot_v4.7.2-stable_win64_console.exe"
set "ROOT=%~dp0..\.."
"%GODOT%" --headless --path "%ROOT%" --script res://tools/report/run_batch.gd -- %*
if errorlevel 1 exit /b 1
"%GODOT%" --headless --path "%ROOT%" --script res://tools/report/make_report.gd
