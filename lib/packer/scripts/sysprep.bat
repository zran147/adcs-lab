@echo off
setlocal

set "OOBE=A:\unattend-oobe.xml"
set "DEST=%SystemRoot%\System32\Sysprep\unattend.xml"

if not exist "%OOBE%" (
    echo [sysprep] missing %OOBE% 1>&2
    exit /b 1
)

copy /Y "%OOBE%" "%DEST%" >nul
if errorlevel 1 (
    echo [sysprep] could not copy %OOBE% to %DEST% 1>&2
    exit /b 1
)

echo [sysprep] generalizing the baseline box...
"%SystemRoot%\System32\Sysprep\sysprep.exe" /generalize /oobe /shutdown /quiet /unattend:"%DEST%"
exit /b %ERRORLEVEL%
