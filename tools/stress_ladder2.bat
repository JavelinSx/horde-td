@echo off
set G=C:\Users\Boot\Tools\Godot\Godot_v4.7.2-stable_win64_console.exe
set P=C:\Users\Boot\Projects\horde-td
if exist "%P%\tools\out\load_log.jsonl" move /Y "%P%\tools\out\load_log.jsonl" "%P%\tools\out\stress_leftover.jsonl"
for %%N in (1000 2000 3000 4000 5000 6000) do (
  "%G%" --path "%P%" -- --stress-models=%%N --load-secs=20 > "%P%\tools\out\stress2_console_%%N.log" 2>&1
  move /Y "%P%\tools\out\load_log.jsonl" "%P%\tools\out\stress2_%%N.jsonl"
)
for %%N in (1000 2000 3000 4000 5000 6000) do (
  "%G%" --path "%P%" -- --stress-models=%%N --stress-lod --load-secs=20 > "%P%\tools\out\stresslod_console_%%N.log" 2>&1
  move /Y "%P%\tools\out\load_log.jsonl" "%P%\tools\out\stresslod_%%N.jsonl"
)
echo LADDER2 DONE
