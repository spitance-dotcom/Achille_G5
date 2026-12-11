@echo off
rem Lance l agent Boomer (icone pres de l horloge), sans fenetre.
start "" powershell.exe -NoProfile -WindowStyle Hidden -File "%~dp0Boomer-Agent.ps1"
