@echo off
rem 隐私警告：导出清单（apps.json / apps.csv / icons\）含你设备上安装的应用信息，
rem 仅限本机生成自己的伪装形象使用，禁止提交仓库、公开发布或分发。
setlocal
chcp 65001 >nul
powershell.exe -NoProfile -ExecutionPolicy Bypass -File "%~dp0export-app-icons.ps1" %*
set "EXITCODE=%ERRORLEVEL%"
endlocal & exit /b %EXITCODE%
