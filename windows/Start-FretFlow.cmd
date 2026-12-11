@echo off
setlocal
cd /d "%~dp0"
where py >nul 2>&1
if errorlevel 1 goto fallback
for %%V in (3.12 3.11 3.13) do (
  py -%%V -c "pass" >nul 2>&1
  if not errorlevel 1 (
    py -%%V "%~dp0bootstrap.py" %*
    goto done
  )
)
:fallback
python "%~dp0bootstrap.py" %*
:done
if errorlevel 1 pause
