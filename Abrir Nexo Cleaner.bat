@echo off
rem Abre o Nexo Cleaner da unidade C: (o Windows vai pedir permissao de administrador).
start "" powershell.exe -NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File "%~dp0NexoCleaner.ps1"
