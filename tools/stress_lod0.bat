@echo off
rem Лестница FPS с новыми iron-мешами: --stress-lod (агрегация количества по
rem стадиям: каждый 2-й -> группы 10:1 -> гигант), --all-lod0 — все рисуемые
rem юниты мешем LOD0, --models-race=iron. Окно открыто, без Movie Maker.
set G=C:\Users\Boot\Tools\Godot\Godot_v4.7.2-stable_win64_console.exe
set P=C:\Users\Boot\Projects\horde-td
if exist "%P%\tools\out\load_log.jsonl" move /Y "%P%\tools\out\load_log.jsonl" "%P%\tools\out\stress_leftover.jsonl"
for %%N in (1000 2000 3000 4000 5000 6000) do (
  "%G%" --path "%P%" -- --stress-models=%%N --stress-lod --models-race=iron --all-lod0 --load-secs=20 > "%P%\tools\out\lod0_console_%%N.log" 2>&1
  move /Y "%P%\tools\out\load_log.jsonl" "%P%\tools\out\lod0_%%N.jsonl"
)
echo LOD0 LADDER DONE
