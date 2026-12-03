@echo off
rem ============================================================================
rem  tests/run_all.bat - unified headless test runner for horde-td (Godot 4.7.2)
rem
rem  Runs EVERY tests/test_*.gd through headless Godot, one by one,
rem  collects exit codes, prints PASS/FAIL per test and a final summary.
rem  Exit code: 0 only if all tests are green, 1 if any test failed,
rem              2 on setup problems (Godot / project / no tests found).
rem
rem  bench_scale.gd is a benchmark, not a test - it is skipped explicitly.
rem
rem  Notes on a cmd.exe trap:
rem    %ERRORLEVEL% is expanded when the whole command line is parsed, so
rem    "... godot ... & echo %ERRORLEVEL%" always prints the value from BEFORE
rem    the run. Therefore exit codes here are checked with "if errorlevel 1"
rem    and every test is executed inside a "call :subroutine".
rem
rem  Overrides (optional):
rem    set GODOT=<path to godot console exe>
rem    set TESTLOGDIR=<dir for per-test logs>
rem    set FAILONERRMARK=0   - do not fail a test on runtime-error markers
rem ============================================================================
setlocal enableextensions enabledelayedexpansion

if not defined GODOT set "GODOT=C:\Users\Boot\Tools\Godot\Godot_v4.7.2-stable_win64_console.exe"
if not defined TESTLOGDIR set "TESTLOGDIR=%TEMP%\horde_td_tests"
if not defined FAILONERRMARK set "FAILONERRMARK=1"

set "PROJECT=%~dp0.."
set "TESTDIR=%~dp0"

if not exist "%GODOT%" (
	echo [FATAL] Godot executable not found: "%GODOT%"
	echo         Set it with:  set GODOT=^<full path to Godot_v4.7.2-stable_win64_console.exe^>
	exit /b 2
)
if not exist "%PROJECT%\project.godot" (
	echo [FATAL] project.godot not found in "%PROJECT%"
	exit /b 2
)
if not exist "%TESTLOGDIR%\" md "%TESTLOGDIR%" >nul 2>&1

set /a TOTAL=0
set /a PASSED=0
set /a FAILED=0
set "FAIL_LIST="
set "SKIP_LIST="

echo ============================================================
echo  horde-td test run
echo  Godot   : %GODOT%
echo  Project : %PROJECT%
echo  Logs    : %TESTLOGDIR%
echo ============================================================

for %%F in ("%TESTDIR%test_*.gd") do (
	call :run_one "%%~nF"
)

echo.
echo ============================================================
echo  SUMMARY
echo ============================================================
if defined SKIP_LIST echo  Skipped (not a test):%SKIP_LIST%
if %TOTAL%==0 (
	echo  No tests/test_*.gd files found - nothing was run.
	exit /b 2
)
echo  Total: %TOTAL%    PASS: %PASSED%    FAIL: %FAILED%
if %FAILED%==0 (
	echo  RESULT: ALL TESTS GREEN
	echo ============================================================
	exit /b 0
)
echo  RESULT: FAILURES IN:%FAIL_LIST%
echo ============================================================
exit /b 1


rem ----------------------------------------------------------------------------
rem  :run_one <test name without extension>
rem  Runs a single test, updates counters, prints PASS/FAIL.
rem  Keeps the same scope (no setlocal) so counters survive the call.
rem ----------------------------------------------------------------------------
:run_one
set "NAME=%~1"
if /i "%NAME%"=="bench_scale" (
	echo.
	echo === %NAME% === SKIPPED ^(benchmark, not a test^)
	set "SKIP_LIST=%SKIP_LIST% %NAME%"
	goto :eof
)

set /a TOTAL+=1
set "LOG=%TESTLOGDIR%\%NAME%.log"
if exist "%LOG%" del /f /q "%LOG%" >nul 2>&1

echo.
echo === %NAME% ===
"%GODOT%" --headless --path "%PROJECT%" --script "tests/%NAME%.gd" > "%LOG%" 2>&1

rem  cmd trap avoided: "if errorlevel 1" reads the LIVE exit code.
if errorlevel 1 (
	set "REASON=non-zero exit code"
	goto :run_one_failed
)

rem  Extra safety net: some older tests rely on assert()/scripts that can die
rem  without setting a non-zero exit code. Runtime-error markers => failure.
if "%FAILONERRMARK%"=="1" (
	findstr /c:"SCRIPT ERROR" /c:"Assertion failed" /c:"TESTS FAIL" "%LOG%" >nul 2>&1
	if not errorlevel 1 (
		set "REASON=runtime-error markers in output"
		goto :run_one_failed
	)
)

set /a PASSED+=1
echo [PASS] %NAME%
if exist "%LOG%" (
	for %%S in ("%LOG%") do if %%~zS GTR 0 (
		echo        output:
		for /f "usebackq delims=" %%L in ("%LOG%") do echo        ^| %%L
	)
)
goto :eof

:run_one_failed
set /a FAILED+=1
set "FAIL_LIST=%FAIL_LIST% %NAME%"
echo [FAIL] %NAME% ^(%REASON%^)
if not exist "%LOG%" (
	echo        ^(no log captured^)
	goto :eof
)
echo        ---- captured output ----
for /f "usebackq delims=" %%L in ("%LOG%") do echo        ^| %%L
echo        ---- end of output ----
goto :eof
