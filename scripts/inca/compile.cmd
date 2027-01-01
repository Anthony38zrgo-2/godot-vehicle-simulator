@echo off
setlocal
call "%~1\VC\Auxiliary\Build\vcvars64.bat" || exit /b 1
rc /nologo /fo "%~2\launcher.res" launcher.rc || exit /b 1
cl /nologo /O2 /MT /Fo"%~2\portable.obj" /Fe"%~2\out\Rally Inca.exe" portable.c "%~2\launcher.res" user32.lib /link /SUBSYSTEM:WINDOWS || exit /b 1
copy /Y "%VCToolsRedistDir%x64\Microsoft.VC143.CRT\vcruntime140.dll" "%~2\out\" >nul || exit /b 1
