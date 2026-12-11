# Boomer-Agent.ps1 — agent de dépannage local pour Windows 11
# Icône près de l'horloge : verte = tout va bien, orange clignotante = problème détecté.
# Lecture seule : l'agent observe le poste et guide l'opérateur. Il ne modifie aucun réglage.
# Registre des incidents : %APPDATA%\Boomer\registre.csv (même format que l'application mobile).

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
[System.Windows.Forms.Application]::EnableVisualStyles()

# --- une seule instance
$mutexCree = $false
$script:mutex = New-Object System.Threading.Mutex($true, "Local\BoomerAgent", [ref]$mutexCree)
if (-not $mutexCree) {
    [System.Windows.Forms.MessageBox]::Show("Boomer est déjà en route (icône près de l'horloge).", "Boomer") | Out-Null
    exit
}

# --- accès Windows en lecture seule
Add-Type @"
using System;
using System.Runtime.InteropServices;
public static class BoomerNative {
    [DllImport("user32.dll")] static extern IntPtr GetForegroundWindow();
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(IntPtr h, IntPtr p);
    [DllImport("user32.dll")] static extern IntPtr GetKeyboardLayout(uint t);
    [DllImport("user32.dll")] static extern int GetSystemMetrics(int i);
    [DllImport("user32.dll")] public static extern bool DestroyIcon(IntPtr h);
    [StructLayout(LayoutKind.Sequential)] struct STICKYKEYS { public uint cbSize; public uint dwFlags; }
    [StructLayout(LayoutKind.Sequential)] struct FILTERKEYS { public uint cbSize; public uint dwFlags; public uint a; public uint b; public uint c; public uint d; }
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint s, ref STICKYKEYS p, uint w);
    [DllImport("user32.dll")] static extern bool SystemParametersInfo(uint a, uint s, ref FILTERKEYS p, uint w);
    public static int ForegroundLangId() {
        uint t = GetWindowThreadProcessId(GetForegroundWindow(), IntPtr.Zero);
        return (int)(GetKeyboardLayout(t).ToInt64() & 0xFFFF);
    }
    [StructLayout(LayoutKind.Sequential)] struct RAWINPUTDEVICELIST { public IntPtr hDevice; public uint dwType; }
    [DllImport("user32.dll")] static extern uint GetRawInputDeviceList([Out] RAWINPUTDEVICELIST[] l, ref uint n, uint s);
    public static int CountRaw(uint type) {
        uint n = 0; uint s = (uint)Marshal.SizeOf(typeof(RAWINPUTDEVICELIST));
        GetRawInputDeviceList(null, ref n, s); if (n == 0) return 0;
        var a = new RAWINPUTDEVICELIST[n + 8]; n = (uint)a.Length;
        uint got = GetRawInputDeviceList(a, ref n, s); if (got == uint.MaxValue) return -1;
        int c = 0; for (int i = 0; i < got; i++) if (a[i].dwType == type) c++; return c;
    }
    public static int MonitorCount() { return GetSystemMetrics(80); }
    public static bool PrimaryIsPortrait() { return GetSystemMetrics(1) > GetSystemMetrics(0); }
    public static bool StickyOn() { var s = new STICKYKEYS(); s.cbSize = 8; SystemParametersInfo(0x3A, 8, ref s, 0); return (s.dwFlags & 1) == 1; }
    public static bool FilterOn() { var f = new FILTERKEYS(); f.cbSize = 24; SystemParametersInfo(0x32, 24, ref f, 0); return (f.dwFlags & 1) == 1; }
}
"@

# --- réglages (fichier facultatif boomer-config.json à côté du script)
$script:dossier = Split-Path -Parent $MyInvocation.MyCommand.Path
$script:cfg = [pscustomobject]@{ unite = ""; poste = $env:COMPUTERNAME; langue_attendue = "fr-FR"; intervalle_secondes = 5 }
$cfgPath = Join-Path $script:dossier "boomer-config.json"
if (Test-Path $cfgPath) {
    try { $lu = Get-Content $cfgPath -Raw -Encoding UTF8 | ConvertFrom-Json; foreach ($p in $lu.PSObject.Properties) { if ("$($p.Value)" -ne "") { $script:cfg.($p.Name) = $p.Value } } } catch {}
}
$script:langAttendue = [Globalization.CultureInfo]::GetCultureInfo($script:cfg.langue_attendue).LCID
$script:regDir = Join-Path $env:APPDATA "Boomer"
$script:regPath = Join-Path $script:regDir "registre.csv"
New-Item -ItemType Directory -Force -Path $script:regDir | Out-Null

# --- mesures
# mesures instantanées (aucune requête lente) : appareils d'entrée bruts et cartes réseau .NET
function Compter($classe) { if ($classe -eq "Mouse") { [BoomerNative]::CountRaw(0) } else { [BoomerNative]::CountRaw(1) } }
function ReseauActif { @([System.Net.NetworkInformation.NetworkInterface]::GetAllNetworkInterfaces() | Where-Object {
    $_.OperationalStatus -eq "Up" -and ("$($_.NetworkInterfaceType)" -in @("Ethernet", "Wireless80211")) -and $_.Description -notmatch "TAP|Wintun|OpenVPN|Virtual|Hyper-V|VPN|Loopback|Bluetooth" }).Count }
$script:base = @{ souris = (Compter "Mouse"); clavier = (Compter "Keyboard"); ecrans = [BoomerNative]::MonitorCount(); reseau = (ReseauActif) }

# --- pannes surveillées : n° de fiche de la matrice, texte du pop-up, test
$script:pannes = @(
    @{ id = "souris"; fiche = 22; titre = "Votre souris semble débranchée"; cause = "Une souris vient de disparaître de la liste des appareils branchés."
       etapes = @("Rebranchez le câble de la souris.", "Essayez un autre port USB.", "Souris sans fil : vérifiez l'interrupteur, les piles et le petit récepteur USB.")
       test = { $n = Compter "Mouse"; if ($n -gt $script:base.souris) { $script:base.souris = $n }; $n -ge 0 -and $n -lt $script:base.souris } }
    @{ id = "clavier"; fiche = 20; titre = "Votre clavier semble débranché"; cause = "Un clavier vient de disparaître de la liste des appareils branchés."
       etapes = @("Rebranchez le câble du clavier.", "Essayez un autre port USB.", "Clavier sans fil : changez les piles.")
       test = { $n = Compter "Keyboard"; if ($n -gt $script:base.clavier) { $script:base.clavier = $n }; $n -ge 0 -and $n -lt $script:base.clavier } }
    @{ id = "qwerty"; fiche = 14; titre = "Votre clavier est passé dans une autre langue"; cause = "La disposition active n'est plus le français (AZERTY) : vous tapez sans doute Q à la place de A."
       etapes = @("Appuyez sur Alt gauche + Maj.", "Ou Windows + Espace jusqu'à lire FRA en bas à droite.")
       test = { $l = [BoomerNative]::ForegroundLangId(); $l -ne 0 -and $l -ne $script:langAttendue } }
    @{ id = "ecran"; fiche = 5; titre = "Un écran ne s'affiche plus"; cause = "Windows voit moins d'écrans qu'au démarrage de Boomer."
       etapes = @("Vérifiez que l'écran est allumé et que son câble est bien enfoncé aux deux bouts.", "Appuyez sur Windows + P puis choisissez « Étendre ».", "Sur l'écran, bouton Input/Source : choisissez HDMI ou DisplayPort.")
       test = { $n = [BoomerNative]::MonitorCount(); if ($n -gt $script:base.ecrans) { $script:base.ecrans = $n }; $n -lt $script:base.ecrans } }
    @{ id = "pivote"; fiche = 3; titre = "Votre écran est tourné"; cause = "L'écran principal est passé en mode portrait (raccourci Ctrl + Alt + flèche)."
       etapes = @("Appuyez ensemble sur Ctrl + Alt + flèche du haut.", "Sinon : clic droit sur le bureau > Paramètres d'affichage > Orientation : Paysage.")
       test = { [BoomerNative]::PrimaryIsPortrait() } }
    @{ id = "reseau"; fiche = 33; titre = "Plus de connexion réseau"; cause = "Aucune carte réseau n'est connectée."
       etapes = @("Vérifiez le câble réseau au PC et à la prise murale.", "Portable : vérifiez que le mode avion est désactivé (panneau en bas à droite).", "Redémarrez le PC si rien ne change.")
       test = { $n = ReseauActif; if ($n -gt $script:base.reseau) { $script:base.reseau = $n }; $script:base.reseau -gt 0 -and $n -eq 0 }; confirmations = 2 }
    @{ id = "remanentes"; fiche = 15; titre = "Les touches rémanentes sont activées"; cause = "Maj a sans doute été pressée 5 fois : Ctrl, Alt et Maj restent « collées »."
       etapes = @("Appuyez 5 fois sur Maj puis répondez Non.", "Ou Paramètres > Accessibilité > Clavier : désactivez Touches rémanentes.")
       test = { [BoomerNative]::StickyOn() } }
    @{ id = "filtres"; fiche = 16; titre = "Les touches filtres sont activées"; cause = "Maj droite a été maintenue 8 secondes : le clavier ignore les frappes rapides."
       etapes = @("Maintenez Maj droite 8 secondes.", "Ou Paramètres > Accessibilité > Clavier : désactivez Touches filtres.")
       test = { [BoomerNative]::FilterOn() } }
)

# --- registre CSV (format commun avec l'application mobile)
function Ecrire-Registre($panne, $resultat, $etapes, $mode) {
    if (-not (Test-Path $script:regPath)) { Set-Content -Path $script:regPath -Value '"date";"unite";"poste";"fiche";"probleme";"identification";"resultat";"etapes"' -Encoding UTF8 }
    $vals = @((Get-Date).ToString("s"), $script:cfg.unite, $script:cfg.poste, $panne.fiche, $panne.titre, $mode, $resultat, ($etapes -join " / "))
    Add-Content -Path $script:regPath -Value (($vals | ForEach-Object { '"' + ("$_" -replace '"', '""') + '"' }) -join ";") -Encoding UTF8
}

# --- icônes dessinées (rond coloré + B)
function Faire-Icone($couleur) {
    $bmp = New-Object System.Drawing.Bitmap 32, 32
    $g = [System.Drawing.Graphics]::FromImage($bmp)
    $g.SmoothingMode = "AntiAlias"; $g.TextRenderingHint = "AntiAliasGridFit"
    $g.FillEllipse((New-Object System.Drawing.SolidBrush ([System.Drawing.ColorTranslator]::FromHtml($couleur))), 1, 1, 30, 30)
    $f = New-Object System.Drawing.Font("Segoe UI", 15, [System.Drawing.FontStyle]::Bold, [System.Drawing.GraphicsUnit]::Pixel)
    $sf = New-Object System.Drawing.StringFormat; $sf.Alignment = "Center"; $sf.LineAlignment = "Center"
    $g.DrawString("B", $f, [System.Drawing.Brushes]::White, (New-Object System.Drawing.RectangleF(0, 1, 32, 32)), $sf)
    $g.Dispose()
    [System.Drawing.Icon]::FromHandle($bmp.GetHicon())
}
$script:icVert = Faire-Icone "#22a559"; $script:icOrange = Faire-Icone "#ff7a1a"; $script:icPale = Faire-Icone "#c9c9c9"

# --- icône près de l'horloge et menu
$script:tray = New-Object System.Windows.Forms.NotifyIcon
$script:tray.Icon = $script:icVert; $script:tray.Text = "Boomer : tout va bien"; $script:tray.Visible = $true
$menu = New-Object System.Windows.Forms.ContextMenuStrip
$script:miEtat = $menu.Items.Add("Tout va bien"); $script:miEtat.Enabled = $false
[void]$menu.Items.Add("-")
$miVerif = $menu.Items.Add("Vérifier maintenant")
$miGuide = $menu.Items.Add("J'ai un problème… (guide Boomer)")
$miReg = $menu.Items.Add("Ouvrir le registre des incidents")
[void]$menu.Items.Add("-")
$miQuit = $menu.Items.Add("Quitter Boomer")
$script:tray.ContextMenuStrip = $menu

$script:actives = @{}; $script:compte = @{}; $script:report = @{}; $script:popup = $null

function Ouvrir-Guide {
    $g = Join-Path $script:dossier "Boomer-Guide.html"
    if (Test-Path $g) { Start-Process $g } else { [System.Windows.Forms.MessageBox]::Show("Le guide Boomer-Guide.html est introuvable à côté de l'agent.", "Boomer") | Out-Null }
}

# --- mesure de texte (retour à la ligne)
function Hauteur($texte, $police, $largeur) {
    [System.Windows.Forms.TextRenderer]::MeasureText($texte, $police, (New-Object System.Drawing.Size($largeur, 0)), [System.Windows.Forms.TextFormatFlags]::WordBreak).Height
}

# --- fiche pour le technicien
function Montrer-Fiche($panne, $faites) {
    $t = "FICHE BOOMER – " + (Get-Date).ToString("dd/MM/yyyy HH:mm") + "`r`nProblème : $($panne.titre) (fiche n°$($panne.fiche))`r`nDétecté automatiquement par l'agent`r`nÉtapes faites :`r`n" +
         $(if (@($faites).Count) { (@($faites) | ForEach-Object { "  + $_" }) -join "`r`n" } else { "  (aucune cochée)" }) +
         "`r`nRésultat : non résolu – intervention demandée`r`nUnité : $($script:cfg.unite)`r`nPoste : $($script:cfg.poste)"
    $f = New-Object System.Windows.Forms.Form
    $f.Text = "Boomer – fiche pour le technicien"; $f.ClientSize = New-Object System.Drawing.Size(444, 322); $f.StartPosition = "CenterScreen"; $f.TopMost = $true
    $f.Font = New-Object System.Drawing.Font("Segoe UI", 10); $f.FormBorderStyle = "FixedDialog"; $f.MaximizeBox = $false; $f.MinimizeBox = $false
    $tb = New-Object System.Windows.Forms.TextBox; $tb.Multiline = $true; $tb.ReadOnly = $true; $tb.ScrollBars = "Vertical"; $tb.Text = $t; $tb.Font = New-Object System.Drawing.Font("Consolas", 10)
    $tb.SetBounds(14, 14, 416, 240); $f.Controls.Add($tb)
    $bc = New-Object System.Windows.Forms.Button; $bc.Text = "Copier la fiche"; $bc.SetBounds(14, 266, 200, 42); $bc.BackColor = [System.Drawing.ColorTranslator]::FromHtml("#ff5a36"); $bc.ForeColor = [System.Drawing.Color]::White; $bc.FlatStyle = "Flat"
    $bc.Add_Click({ [System.Windows.Forms.Clipboard]::SetText($script:ficheTexte.Text); $this.Text = "Fiche copiée" })
    $bf = New-Object System.Windows.Forms.Button; $bf.Text = "Fermer"; $bf.SetBounds(230, 266, 200, 42); $bf.Add_Click({ $this.FindForm().Close() })
    $f.Controls.AddRange(@($bc, $bf))
    $script:ficheTexte = $tb
    [void]$f.Show()
}

function Etapes-Cochees { @($script:popupCases | Where-Object { $_.Checked } | ForEach-Object { $_.Text.Substring($_.Text.IndexOf(". ") + 2) }) }

# --- pop-up de marche à suivre (en bas à droite, au-dessus de l'horloge)
function Montrer-Popup($panne) {
    if ($script:popup -and -not $script:popup.IsDisposed) { $script:popup.Close() }
    $w = 440
    $f = New-Object System.Windows.Forms.Form
    $f.Text = "Boomer"; $f.FormBorderStyle = "FixedToolWindow"; $f.TopMost = $true; $f.ShowInTaskbar = $false
    $f.BackColor = [System.Drawing.Color]::White; $f.Font = New-Object System.Drawing.Font("Segoe UI", 10)
    $bandeau = New-Object System.Windows.Forms.Panel; $bandeau.BackColor = [System.Drawing.ColorTranslator]::FromHtml("#ff7a1a"); $bandeau.SetBounds(0, 0, $w, 8); $f.Controls.Add($bandeau)
    $lt = New-Object System.Windows.Forms.Label; $lt.Text = $panne.titre; $lt.Font = New-Object System.Drawing.Font("Segoe UI", 13, [System.Drawing.FontStyle]::Bold)
    $ht = Hauteur $lt.Text $lt.Font ($w - 32); $lt.SetBounds(16, 18, ($w - 32), $ht); $f.Controls.Add($lt)
    $y = 18 + $ht + 4
    $lc = New-Object System.Windows.Forms.Label; $lc.Text = $panne.cause; $lc.ForeColor = [System.Drawing.Color]::DimGray
    $hc = Hauteur $lc.Text $f.Font ($w - 32); $lc.SetBounds(16, $y, ($w - 32), $hc); $f.Controls.Add($lc)
    $y += $hc + 12
    $script:popupCases = @()
    $i = 1
    foreach ($e in $panne.etapes) {
        $cb = New-Object System.Windows.Forms.CheckBox; $cb.Text = "$i. $e"; $cb.AutoSize = $false; $cb.CheckAlign = "TopLeft"; $cb.TextAlign = "TopLeft"
        $hcb = [Math]::Max(26, (Hauteur $cb.Text $f.Font ($w - 70)) + 6)
        $cb.SetBounds(18, $y, ($w - 36), $hcb); $f.Controls.Add($cb); $script:popupCases += $cb
        $y += $hcb + 6; $i++
    }
    $y += 8
    $gras = New-Object System.Drawing.Font("Segoe UI", 10, [System.Drawing.FontStyle]::Bold)
    $bok = New-Object System.Windows.Forms.Button; $bok.Text = "Problème résolu"; $bok.SetBounds(16, $y, 196, 44)
    $bok.BackColor = [System.Drawing.ColorTranslator]::FromHtml("#22a559"); $bok.ForeColor = [System.Drawing.Color]::White; $bok.FlatStyle = "Flat"; $bok.Font = $gras
    $bko = New-Object System.Windows.Forms.Button; $bko.Text = "Pas résolu"; $bko.SetBounds(228, $y, 196, 44)
    $bko.BackColor = [System.Drawing.ColorTranslator]::FromHtml("#e5372e"); $bko.ForeColor = [System.Drawing.Color]::White; $bko.FlatStyle = "Flat"; $bko.Font = $gras
    $bl = New-Object System.Windows.Forms.LinkLabel; $bl.Text = "Me le rappeler dans 10 minutes"; $bl.AutoSize = $true; $bl.Location = New-Object System.Drawing.Point(16, ($y + 54))
    $f.Controls.AddRange(@($bok, $bko, $bl))
    $f.ClientSize = New-Object System.Drawing.Size($w, ($y + 84))
    $zone = [System.Windows.Forms.Screen]::PrimaryScreen.WorkingArea
    $f.StartPosition = "Manual"; $f.Location = New-Object System.Drawing.Point(($zone.Right - $f.Width - 12), ($zone.Bottom - $f.Height - 12))
    $bok.Add_Click({
        $p = $script:popupPanne
        Ecrire-Registre $p "resolu" (Etapes-Cochees) "auto"
        $script:actives.Remove($p.id); $script:report[$p.id] = (Get-Date).AddMinutes(10)
        $this.FindForm().Close(); Mettre-A-Jour
    })
    $bko.Add_Click({
        $p = $script:popupPanne; $fa = Etapes-Cochees
        Ecrire-Registre $p "transmis" $fa "auto"; $script:report[$p.id] = (Get-Date).AddMinutes(30)
        $this.FindForm().Close(); Montrer-Fiche $p $fa
    })
    $bl.Add_LinkClicked({ $script:report[$script:popupPanne.id] = (Get-Date).AddMinutes(10); $this.FindForm().Close() })
    $f.Tag = $panne.id
    $script:popupPanne = $panne
    $script:popup = $f
    [void]$f.Show(); $f.Activate()
}

# --- état de l'icône
function Mettre-A-Jour {
    if ($script:actives.Count -eq 0) {
        $script:tray.Icon = $script:icVert; $script:tray.Text = "Boomer : tout va bien"; $script:miEtat.Text = "Tout va bien"
    } else {
        $t = ($script:pannes | Where-Object { $script:actives.ContainsKey($_.id) } | Select-Object -First 1).titre
        $script:tray.Text = ("Boomer : " + $t); if ($script:tray.Text.Length -gt 63) { $script:tray.Text = $script:tray.Text.Substring(0, 63) }
        $script:miEtat.Text = "Problème : $t"
    }
}

# --- vérification périodique : alerte dès le 1er constat (2 pour le réseau, qui peut avoir des micro-coupures)
function Verifier {
    foreach ($p in $script:pannes) {
        $ko = $false; try { $ko = [bool](& $p.test) } catch { $ko = $false }
        if ($ko) {
            $script:compte[$p.id] = 1 + [int]$script:compte[$p.id]
            if ($script:compte[$p.id] -ge $(if ($p.confirmations) { $p.confirmations } else { 1 }) -and -not $script:actives.ContainsKey($p.id)) {
                $script:actives[$p.id] = $true
                $snooze = $script:report[$p.id]
                if (-not $snooze -or (Get-Date) -gt $snooze) {
                    $script:tray.ShowBalloonTip(5000, "Boomer", $p.titre, "Warning")
                    Montrer-Popup $p
                }
            }
        } else {
            $script:compte[$p.id] = 0
            if ($script:actives.ContainsKey($p.id)) {
                $script:actives.Remove($p.id)
                if ($script:popup -and -not $script:popup.IsDisposed -and $script:popup.Tag -eq $p.id) {
                    $script:popup.Close(); Ecrire-Registre $p "resolu" @() "auto"
                    $script:tray.ShowBalloonTip(3000, "Boomer", "C'est réglé, merci !", "Info")
                }
            }
        }
    }
    Mettre-A-Jour
}

# --- minuteries
$script:clign = $false
$tBlink = New-Object System.Windows.Forms.Timer; $tBlink.Interval = 600
$tBlink.Add_Tick({ if ($script:actives.Count -gt 0) { $script:clign = -not $script:clign; $script:tray.Icon = $(if ($script:clign) { $script:icOrange } else { $script:icPale }) } })
$tCheck = New-Object System.Windows.Forms.Timer; $tCheck.Interval = [int]$script:cfg.intervalle_secondes * 1000
$tCheck.Add_Tick({ Verifier })

$miVerif.Add_Click({ $script:report = @{}; Verifier; if ($script:actives.Count -eq 0) { $script:tray.ShowBalloonTip(3000, "Boomer", "Aucun problème détecté sur ce poste.", "Info") } })
$miGuide.Add_Click({ Ouvrir-Guide })
$miReg.Add_Click({ if (Test-Path $script:regPath) { Start-Process $script:regPath } else { [System.Windows.Forms.MessageBox]::Show("Aucun incident enregistré pour l'instant.", "Boomer") | Out-Null } })
$script:tray.Add_MouseClick({ param($s, $e) if ($e.Button -eq "Left") {
    $act = $script:pannes | Where-Object { $script:actives.ContainsKey($_.id) } | Select-Object -First 1
    if ($act) { $script:report.Remove($act.id); Montrer-Popup $act } else { $script:tray.ShowBalloonTip(3000, "Boomer", "Tout va bien. Clic droit pour le menu.", "Info") } } })
$script:ctx = New-Object System.Windows.Forms.ApplicationContext
$miQuit.Add_Click({ $tCheck.Stop(); $tBlink.Stop(); $script:tray.Visible = $false; $script:tray.Dispose(); $script:ctx.ExitThread() })

$tBlink.Start(); $tCheck.Start(); Verifier
$script:tray.ShowBalloonTip(4000, "Boomer est en route", "Je surveille ce poste. Clic droit sur le B pour le menu.", "Info")
[System.Windows.Forms.Application]::Run($script:ctx)
$script:mutex.ReleaseMutex()
