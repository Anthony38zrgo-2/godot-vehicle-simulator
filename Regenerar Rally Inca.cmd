@echo off
cd /d "%~dp0"
python -u scripts\inca\bundle.py
if errorlevel 1 (
    echo No se pudo regenerar Rally Inca. Revisa el error anterior.
    pause
    exit /b 1
)
echo Listo. Abre "build\bundle\Rally Inca.exe".
pause
