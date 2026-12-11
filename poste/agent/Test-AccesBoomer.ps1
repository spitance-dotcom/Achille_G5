# Test-AccesBoomer.ps1
# Vérifie ce qu'un utilisateur standard peut LIRE sur son poste Windows 11,
# pour savoir quelles pannes Boomer pourrait détecter seul.
# Ce script ne modifie rien. Il écrit un rapport sur le Bureau.

$res = New-Object System.Collections.Generic.List[object]
function Test-Acces($nom, $bloc) {
    try {
        $v = & $bloc
        if ($null -eq $v -or "$v" -eq "") { $etat = "Vide"; $v = "(aucune donnée renvoyée)" } else { $etat = "OK" }
    } catch {
        $etat = "Refusé / erreur"; $v = $_.Exception.Message
    }
    $res.Add([pscustomobject]@{ Test = $nom; Etat = $etat; Valeur = ("$v" -replace "\s+", " ").Trim() })
}

# 1. Contexte
Test-Acces "Utilisateur" { "$env:USERDOMAIN\$env:USERNAME" }
Test-Acces "Droits administrateur" {
    $p = New-Object Security.Principal.WindowsPrincipal([Security.Principal.WindowsIdentity]::GetCurrent())
    if ($p.IsInRole([Security.Principal.WindowsBuiltInRole]::Administrator)) { "OUI (attention : le test doit se faire avec un compte standard)" } else { "Non (compte standard)" }
}
Test-Acces "Version de Windows" { (Get-CimInstance Win32_OperatingSystem).Caption }
Test-Acces "Mode de langage PowerShell" { $ExecutionContext.SessionState.LanguageMode }
Test-Acces "Stratégie d'exécution" { (Get-ExecutionPolicy -List | ForEach-Object { "$($_.Scope)=$($_.ExecutionPolicy)" }) -join " ; " }

# 2. Souris et clavier
Test-Acces "Souris détectées (PnP)" { (Get-PnpDevice -Class Mouse -PresentOnly -ErrorAction Stop | Where-Object Status -eq "OK" | Select-Object -ExpandProperty FriendlyName) -join " | " }
Test-Acces "Claviers détectés (PnP)" { (Get-PnpDevice -Class Keyboard -PresentOnly -ErrorAction Stop | Where-Object Status -eq "OK" | Select-Object -ExpandProperty FriendlyName) -join " | " }
Test-Acces "Souris (méthode de secours CIM)" { (Get-CimInstance Win32_PointingDevice | Select-Object -ExpandProperty Name) -join " | " }

# 3. Écrans
Add-Type -AssemblyName System.Windows.Forms -ErrorAction SilentlyContinue
Test-Acces "Nombre d'écrans actifs" { [System.Windows.Forms.Screen]::AllScreens.Count }
Test-Acces "Écrans branchés (PnP)" { (Get-PnpDevice -Class Monitor -PresentOnly -ErrorAction Stop | Select-Object -ExpandProperty FriendlyName) -join " | " }
Test-Acces "Résolution / orientation écran principal" { $b = [System.Windows.Forms.Screen]::PrimaryScreen.Bounds; "$($b.Width) x $($b.Height)" + $(if ($b.Height -gt $b.Width) { " (portrait : écran peut-être pivoté)" } else { "" }) }

# 4. Clavier : disposition, verrous, accessibilité
Test-Acces "Disposition clavier active" { [System.Windows.Forms.InputLanguage]::CurrentInputLanguage.Culture.Name + " / " + [System.Windows.Forms.InputLanguage]::CurrentInputLanguage.LayoutName }
Test-Acces "Langues installées" { @((Get-WinUserLanguageList).LanguageTag) -join ", " }
Test-Acces "Verr Maj / Verr Num" { "Verr Maj=" + [Console]::CapsLock + " ; Verr Num=" + [Console]::NumberLock }
Test-Acces "Touches rémanentes (Flags)" { $f = (Get-ItemProperty "HKCU:\Control Panel\Accessibility\StickyKeys").Flags; "$f" + $(if ([int]$f -band 1) { " (ACTIVÉES)" } else { " (désactivées)" }) }
Test-Acces "Touches filtres (Flags)" { $f = (Get-ItemProperty "HKCU:\Control Panel\Accessibility\Keyboard Response").Flags; "$f" + $(if ([int]$f -band 1) { " (ACTIVÉES)" } else { " (désactivées)" }) }

# 5. Son et caméra
Test-Acces "Périphériques audio (PnP)" { (Get-PnpDevice -Class AudioEndpoint -PresentOnly -ErrorAction Stop | Where-Object Status -eq "OK" | Select-Object -ExpandProperty FriendlyName) -join " | " }
Test-Acces "Caméras (PnP)" { (Get-PnpDevice -Class Camera, Image -PresentOnly -ErrorAction Stop | Select-Object -ExpandProperty FriendlyName) -join " | " }

# 6. Réseau
Test-Acces "Cartes réseau (Get-NetAdapter)" { (Get-NetAdapter -ErrorAction Stop | ForEach-Object { "$($_.Name)=$($_.Status)" }) -join " ; " }
Test-Acces "Cartes réseau (méthode de secours CIM)" { (Get-CimInstance Win32_NetworkAdapter -Filter "NetConnectionID IS NOT NULL" | ForEach-Object { "$($_.NetConnectionID)=$($_.NetConnectionStatus)" }) -join " ; " }
Test-Acces "Lecteurs réseau" { (Get-CimInstance Win32_MappedLogicalDisk | ForEach-Object { "$($_.Name) $($_.ProviderName)" }) -join " ; " }

# 7. Impression
Test-Acces "Imprimantes et état" { (Get-Printer -ErrorAction Stop | ForEach-Object { "$($_.Name)=$($_.PrinterStatus)" }) -join " ; " }
Test-Acces "Imprimante par défaut" { (Get-CimInstance Win32_Printer -Filter "Default=TRUE").Name }
Test-Acces "Documents en file d'attente" { $n = 0; Get-Printer -ErrorAction Stop | ForEach-Object { $n += @(Get-PrintJob -PrinterName $_.Name -ErrorAction SilentlyContinue).Count }; "$n document(s)" }

# 8. Outlook (seulement s'il est ouvert)
Test-Acces "Outlook hors connexion ?" {
    $o = [Runtime.InteropServices.Marshal]::GetActiveObject("Outlook.Application")
    if ($o.Session.Offline) { "OUI : Travail hors connexion" } else { "Non : connecté" }
}

# 9. Alimentation et capacité à afficher un pop-up
Test-Acces "Délai d'extinction écran" { $l = @(powercfg /query SCHEME_CURRENT SUB_VIDEO VIDEOIDLE | Select-String "0x[0-9a-fA-F]{8}"); "secteur : " + ([Convert]::ToInt32($l[-2].Matches[0].Value, 16) / 60) + " min ; batterie : " + ([Convert]::ToInt32($l[-1].Matches[0].Value, 16) / 60) + " min (0 = jamais)" }
Test-Acces "Affichage d'une icône près de l'horloge" { $i = New-Object System.Windows.Forms.NotifyIcon; $i.Dispose(); "possible" }

# Rapport
$bureau = [Environment]::GetFolderPath("Desktop")
$fichier = Join-Path $bureau ("Rapport-Boomer-" + (Get-Date -Format "yyyyMMdd-HHmm") + ".txt")
$res | Format-Table -AutoSize -Wrap | Out-String -Width 220 | Tee-Object -FilePath $fichier
Write-Host ""
Write-Host "Rapport enregistré : $fichier"
Write-Host "OK = Boomer peut lire cette information. Refusé = il faudra une autre méthode ou une autorisation."
