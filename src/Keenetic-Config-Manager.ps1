#requires -Version 5.1
<#
Keenetic Config Manager v2.1.0
Standalone safe updater for WireGuard / AmneziaWG / AmneziaWG 2.0 plus static route management on KeeneticOS.
Uses its own credentials, logs, rollback data and safety backups.
#>

[CmdletBinding()]
param(
    [switch]$StatusWorker,
    [switch]$RouteWorker,
    [string]$RouteWorkerOutputPath = '',
    [int]$ParentPid = 0
)

Set-StrictMode -Version 2.0
$ErrorActionPreference = 'Stop'

Add-Type -AssemblyName System.Windows.Forms
Add-Type -AssemblyName System.Drawing
Add-Type -AssemblyName System.Net.Http
Add-Type -AssemblyName System.Security
[System.Windows.Forms.Application]::EnableVisualStyles()

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class KeeneticWGUpdaterIdentity
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    public static extern int SetCurrentProcessExplicitAppUserModelID(string appID);
}
"@


# ---------------- DARK UI THEME ----------------
Add-Type -TypeDefinition @"
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Windows.Forms;

public class KcmModernButton : Button
{
    private bool _hover;
    private bool _pressed;
    private bool _accent;
    private string _iconKind = "";

    public bool Accent
    {
        get { return _accent; }
        set { _accent = value; Invalidate(); }
    }

    public string IconKind
    {
        get { return _iconKind; }
        set { _iconKind = value ?? ""; Invalidate(); }
    }

    public KcmModernButton()
    {
        SetStyle(ControlStyles.AllPaintingInWmPaint |
                 ControlStyles.UserPaint |
                 ControlStyles.OptimizedDoubleBuffer |
                 ControlStyles.ResizeRedraw, true);
        FlatStyle = FlatStyle.Flat;
        FlatAppearance.BorderSize = 0;
        UseVisualStyleBackColor = false;
        Cursor = Cursors.Hand;
        TabStop = true;
    }

    protected override void OnMouseEnter(EventArgs e) { _hover = true; Invalidate(); base.OnMouseEnter(e); }
    protected override void OnMouseLeave(EventArgs e) { _hover = false; _pressed = false; Invalidate(); base.OnMouseLeave(e); }
    protected override void OnMouseDown(MouseEventArgs mevent) { if (mevent.Button == MouseButtons.Left) _pressed = true; Invalidate(); base.OnMouseDown(mevent); }
    protected override void OnMouseUp(MouseEventArgs mevent) { _pressed = false; Invalidate(); base.OnMouseUp(mevent); }
    protected override void OnEnabledChanged(EventArgs e) { Invalidate(); base.OnEnabledChanged(e); }
    protected override void OnResize(EventArgs e)
    {
        base.OnResize(e);
        if (Width > 4 && Height > 4)
        {
            using (GraphicsPath p = RoundRect(new Rectangle(0,0,Width-1,Height-1), 10))
            {
                Region old = Region;
                Region = new Region(p);
                if (old != null) old.Dispose();
            }
        }
    }

    private static GraphicsPath RoundRect(Rectangle r, int radius)
    {
        GraphicsPath path = new GraphicsPath();
        int d = Math.Min(radius * 2, Math.Min(r.Width, r.Height));
        if (d <= 2) { path.AddRectangle(r); return path; }
        path.AddArc(r.Left, r.Top, d, d, 180, 90);
        path.AddArc(r.Right - d, r.Top, d, d, 270, 90);
        path.AddArc(r.Right - d, r.Bottom - d, d, d, 0, 90);
        path.AddArc(r.Left, r.Bottom - d, d, d, 90, 90);
        path.CloseFigure();
        return path;
    }

    private void DrawIcon(Graphics g, Rectangle r, Color c)
    {
        if (String.IsNullOrEmpty(_iconKind)) return;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        using (Pen p = new Pen(c, 1.8f))
        {
            p.StartCap = LineCap.Round;
            p.EndCap = LineCap.Round;
            int cx = r.Left + r.Width / 2;
            int cy = r.Top + r.Height / 2;
            string k = _iconKind.ToLowerInvariant();
            if (k == "refresh")
            {
                g.DrawArc(p, r.Left+2, r.Top+2, r.Width-4, r.Height-4, 35, 275);
                g.DrawLine(p, r.Right-4, r.Top+3, r.Right-3, r.Top+8);
                g.DrawLine(p, r.Right-4, r.Top+3, r.Right-9, r.Top+4);
            }
            else if (k == "folder")
            {
                Point[] pts = { new Point(r.Left+2,r.Top+6), new Point(r.Left+7,r.Top+6), new Point(r.Left+9,r.Top+9), new Point(r.Right-2,r.Top+9), new Point(r.Right-4,r.Bottom-3), new Point(r.Left+3,r.Bottom-3) };
                g.DrawPolygon(p, pts);
                g.DrawLine(p, r.Left+2, r.Top+6, r.Left+2, r.Bottom-5);
            }
            else if (k == "shield")
            {
                Point[] pts = { new Point(cx,r.Top+2), new Point(r.Right-3,r.Top+5), new Point(r.Right-4,r.Bottom-7), new Point(cx,r.Bottom-2), new Point(r.Left+4,r.Bottom-7), new Point(r.Left+3,r.Top+5) };
                g.DrawPolygon(p, pts);
                g.DrawLine(p,cx,r.Top+7,cx,r.Bottom-7);
            }
            else if (k == "undo")
            {
                g.DrawArc(p, r.Left+3,r.Top+4,r.Width-6,r.Height-7,205,275);
                g.DrawLine(p,r.Left+3,cy,r.Left+8,cy-5);
                g.DrawLine(p,r.Left+3,cy,r.Left+9,cy+2);
            }
            else if (k == "baseline")
            {
                g.DrawEllipse(p,r.Left+3,r.Top+3,r.Width-6,r.Height-6);
                g.DrawLine(p,cx,cy,cx,r.Top+7);
                g.DrawLine(p,cx,cy,r.Right-6,cy);
            }
            else if (k == "router")
            {
                g.DrawRectangle(p,r.Left+3,r.Top+9,r.Width-6,r.Height-12);
                g.DrawLine(p,r.Left+7,r.Top+9,r.Left+4,r.Top+3);
                g.DrawLine(p,r.Right-7,r.Top+9,r.Right-4,r.Top+3);
                g.DrawEllipse(p,r.Left+7,r.Bottom-7,2,2);
                g.DrawEllipse(p,r.Left+12,r.Bottom-7,2,2);
            }
            else if (k == "database")
            {
                g.DrawEllipse(p,r.Left+4,r.Top+3,r.Width-8,6);
                g.DrawLine(p,r.Left+4,r.Top+6,r.Left+4,r.Bottom-5);
                g.DrawLine(p,r.Right-4,r.Top+6,r.Right-4,r.Bottom-5);
                g.DrawArc(p,r.Left+4,r.Bottom-8,r.Width-8,6,0,180);
                g.DrawArc(p,r.Left+4,r.Top+9,r.Width-8,6,0,180);
            }
            else if (k == "power")
            {
                g.DrawArc(p,r.Left+3,r.Top+4,r.Width-6,r.Height-6,-45,270);
                g.DrawLine(p,cx,r.Top+1,cx,cy+2);
            }
            else if (k == "log")
            {
                g.DrawRectangle(p,r.Left+4,r.Top+2,r.Width-8,r.Height-4);
                g.DrawLine(p,r.Left+8,r.Top+7,r.Right-7,r.Top+7);
                g.DrawLine(p,r.Left+8,r.Top+12,r.Right-7,r.Top+12);
                g.DrawLine(p,r.Left+8,r.Top+17,r.Right-10,r.Top+17);
            }
            else if (k == "routes")
            {
                g.DrawLine(p,r.Left+5,cy,r.Right-6,r.Top+5);
                g.DrawLine(p,r.Left+5,cy,r.Right-6,r.Bottom-5);
                g.DrawEllipse(p,r.Left+2,cy-3,6,6);
                g.DrawEllipse(p,r.Right-9,r.Top+2,6,6);
                g.DrawEllipse(p,r.Right-9,r.Bottom-8,6,6);
            }
            else if (k == "close")
            {
                g.DrawEllipse(p,r.Left+2,r.Top+2,r.Width-4,r.Height-4);
                g.DrawLine(p,r.Left+7,r.Top+7,r.Right-7,r.Bottom-7);
                g.DrawLine(p,r.Right-7,r.Top+7,r.Left+7,r.Bottom-7);
            }
        }
    }

    protected override void OnPaint(PaintEventArgs pevent)
    {
        Graphics g = pevent.Graphics;
        g.SmoothingMode = SmoothingMode.AntiAlias;
        Rectangle r = new Rectangle(0,0,Width-1,Height-1);
        Color top, bottom, border, text;
        if (!Enabled)
        {
            top = Color.FromArgb(9,22,36); bottom = Color.FromArgb(8,18,30);
            border = Color.FromArgb(25,54,78); text = Color.FromArgb(92,112,132);
        }
        else if (_accent)
        {
            top = _hover ? Color.FromArgb(15,80,132) : Color.FromArgb(11,54,94);
            bottom = _pressed ? Color.FromArgb(7,35,62) : Color.FromArgb(8,42,74);
            border = _hover ? Color.FromArgb(38,158,255) : Color.FromArgb(24,126,222);
            text = Color.FromArgb(246,250,255);
        }
        else
        {
            top = _hover ? Color.FromArgb(18,40,62) : Color.FromArgb(14,30,48);
            bottom = _pressed ? Color.FromArgb(7,20,34) : Color.FromArgb(10,24,40);
            border = _hover ? Color.FromArgb(46,112,170) : Color.FromArgb(28,63,94);
            text = Color.FromArgb(239,246,252);
        }
        using (GraphicsPath path = RoundRect(r, 10))
        using (LinearGradientBrush bg = new LinearGradientBrush(r, top, bottom, LinearGradientMode.Vertical))
        using (Pen bp = new Pen(border, 1.2f))
        {
            g.FillPath(bg, path);
            g.DrawPath(bp, path);
        }
        Rectangle iconRect = new Rectangle(17,(Height-22)/2,22,22);
        if (!String.IsNullOrEmpty(_iconKind)) DrawIcon(g, iconRect, Enabled ? Color.FromArgb(145,202,255) : Color.FromArgb(70,88,104));
        int leftPad = String.IsNullOrEmpty(_iconKind) ? 12 : 43;
        Rectangle tr = new Rectangle(leftPad,0,Width-leftPad-10,Height);
        TextRenderer.DrawText(g, Text, Font, tr, text, TextFormatFlags.VerticalCenter | TextFormatFlags.HorizontalCenter | TextFormatFlags.EndEllipsis | TextFormatFlags.NoPrefix);
    }
}
"@ -ReferencedAssemblies 'System.Windows.Forms','System.Drawing'

Add-Type -TypeDefinition @"
using System;
using System.Runtime.InteropServices;
public static class KcmWindowStyle
{
    [DllImport("dwmapi.dll")]
    private static extern int DwmSetWindowAttribute(IntPtr hwnd, int attr, ref int value, int size);

    public static void Apply(IntPtr hwnd)
    {
        try {
            int enabled = 1;
            DwmSetWindowAttribute(hwnd, 20, ref enabled, sizeof(int)); // Win10/11 immersive dark mode
            DwmSetWindowAttribute(hwnd, 19, ref enabled, sizeof(int)); // older fallback
            int corner = 2;
            DwmSetWindowAttribute(hwnd, 33, ref corner, sizeof(int));  // rounded corners on Win11
        }
        catch { }
    }
}
"@

$KcmBg        = [System.Drawing.ColorTranslator]::FromHtml('#030812')
$KcmPanel     = [System.Drawing.ColorTranslator]::FromHtml('#06111D')
$KcmSurface   = [System.Drawing.ColorTranslator]::FromHtml('#0A1726')
$KcmSurface2  = [System.Drawing.ColorTranslator]::FromHtml('#0D1D2F')
$KcmBorder    = [System.Drawing.ColorTranslator]::FromHtml('#1C4162')
$KcmBorderHot = [System.Drawing.ColorTranslator]::FromHtml('#1B8FFF')
$KcmText      = [System.Drawing.ColorTranslator]::FromHtml('#F3F7FC')
$KcmMuted     = [System.Drawing.ColorTranslator]::FromHtml('#8398AE')
$KcmBlue      = [System.Drawing.ColorTranslator]::FromHtml('#168BFF')
$KcmBlueDark  = [System.Drawing.ColorTranslator]::FromHtml('#0A345C')
$KcmGreen     = [System.Drawing.ColorTranslator]::FromHtml('#45E29A')
$KcmYellow    = [System.Drawing.ColorTranslator]::FromHtml('#FFC928')
$KcmRed       = [System.Drawing.ColorTranslator]::FromHtml('#FF626D')
$KcmSelection = [System.Drawing.ColorTranslator]::FromHtml('#0D5EA8')

function Set-KcmRoundedRegion {
    param(
        [Parameter(Mandatory)][System.Windows.Forms.Control]$Control,
        [int]$Radius = 10
    )
    try {
        if ($Control.Width -lt 4 -or $Control.Height -lt 4) { return }
        $d = [Math]::Min($Radius * 2, [Math]::Min($Control.Width, $Control.Height))
        $path = [System.Drawing.Drawing2D.GraphicsPath]::new()
        $path.AddArc(0, 0, $d, $d, 180, 90)
        $path.AddArc($Control.Width - $d - 1, 0, $d, $d, 270, 90)
        $path.AddArc($Control.Width - $d - 1, $Control.Height - $d - 1, $d, $d, 0, 90)
        $path.AddArc(0, $Control.Height - $d - 1, $d, $d, 90, 90)
        $path.CloseFigure()
        try { if ($null -ne $Control.Region) { $Control.Region.Dispose() } } catch {}
        $Control.Region = [System.Drawing.Region]::new($path)
        $path.Dispose()
    } catch {}
}

function Set-KcmButtonStyle {
    param(
        [Parameter(Mandatory)][System.Windows.Forms.Button]$Button,
        [switch]$Accent
    )
    if ($Button -is [KcmModernButton]) {
        $Button.Accent = [bool]$Accent
        $Button.Font = [System.Drawing.Font]::new('Segoe UI', 9.6)
        $Button.Cursor = [System.Windows.Forms.Cursors]::Hand
        $Button.Invalidate()
        return
    }

    $Button.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
    $Button.UseVisualStyleBackColor = $false
    $Button.ForeColor = $KcmText
    $Button.BackColor = if ($Accent) { $KcmBlueDark } else { $KcmSurface2 }
    $Button.FlatAppearance.BorderSize = 1
    $Button.FlatAppearance.BorderColor = if ($Accent) { $KcmBorderHot } else { $KcmBorder }
    $Button.FlatAppearance.MouseOverBackColor = if ($Accent) { [System.Drawing.ColorTranslator]::FromHtml('#104B80') } else { [System.Drawing.ColorTranslator]::FromHtml('#132A42') }
    $Button.FlatAppearance.MouseDownBackColor = [System.Drawing.ColorTranslator]::FromHtml('#0B2743')
    $Button.Font = [System.Drawing.Font]::new('Segoe UI', 9.4)
    $Button.Cursor = [System.Windows.Forms.Cursors]::Hand
    Set-KcmRoundedRegion -Control $Button -Radius 9
}

function Set-KcmGridStyle {
    param([Parameter(Mandatory)][System.Windows.Forms.DataGridView]$Grid)
    $Grid.BackgroundColor = $KcmBg
    $Grid.BorderStyle = [System.Windows.Forms.BorderStyle]::None
    $Grid.CellBorderStyle = [System.Windows.Forms.DataGridViewCellBorderStyle]::SingleHorizontal
    $Grid.GridColor = [System.Drawing.ColorTranslator]::FromHtml('#173149')
    $Grid.EnableHeadersVisualStyles = $false
    $Grid.ColumnHeadersBorderStyle = [System.Windows.Forms.DataGridViewHeaderBorderStyle]::None
    $Grid.ColumnHeadersHeight = 34
    $Grid.ColumnHeadersDefaultCellStyle.BackColor = [System.Drawing.ColorTranslator]::FromHtml('#0C1C2D')
    $Grid.ColumnHeadersDefaultCellStyle.ForeColor = $KcmText
    $Grid.ColumnHeadersDefaultCellStyle.SelectionBackColor = [System.Drawing.ColorTranslator]::FromHtml('#0C1C2D')
    $Grid.ColumnHeadersDefaultCellStyle.SelectionForeColor = $KcmText
    $Grid.ColumnHeadersDefaultCellStyle.Font = [System.Drawing.Font]::new('Segoe UI Semibold', 9.2, [System.Drawing.FontStyle]::Bold)
    $Grid.ColumnHeadersDefaultCellStyle.Padding = [System.Windows.Forms.Padding]::new(5,0,5,0)
    $Grid.DefaultCellStyle.BackColor = $KcmPanel
    $Grid.DefaultCellStyle.ForeColor = $KcmText
    $Grid.DefaultCellStyle.SelectionBackColor = [System.Drawing.ColorTranslator]::FromHtml('#0C568F')
    $Grid.DefaultCellStyle.SelectionForeColor = [System.Drawing.Color]::White
    $Grid.DefaultCellStyle.Padding = [System.Windows.Forms.Padding]::new(4,0,4,0)
    $Grid.AlternatingRowsDefaultCellStyle.BackColor = [System.Drawing.ColorTranslator]::FromHtml('#081522')
    $Grid.RowHeadersVisible = $false
    $Grid.RowTemplate.Height = 28
}

function Apply-KcmTheme {
    param([Parameter(Mandatory)][System.Windows.Forms.Control]$Root)

    # Theme code must never prevent the application from starting.
    try {
        if ($Root -is [System.Windows.Forms.Form]) {
            $Root.BackColor = $KcmBg
            $Root.ForeColor = $KcmText
            $Root.Font = [System.Drawing.Font]::new('Segoe UI', 9)
            try { [KcmWindowStyle]::Apply($Root.Handle) } catch {}
        }
    }
    catch {}

    foreach ($control in $Root.Controls) {
        try {
            if ($control -is [System.Windows.Forms.Button]) {
                Set-KcmButtonStyle -Button $control
            }
            elseif ($control -is [System.Windows.Forms.DataGridView]) {
                Set-KcmGridStyle -Grid $control
            }
            elseif ($control -is [System.Windows.Forms.TextBox] -or $control -is [System.Windows.Forms.RichTextBox]) {
                $control.BackColor = $KcmSurface
                $control.ForeColor = $KcmText
                $control.BorderStyle = [System.Windows.Forms.BorderStyle]::FixedSingle
            }
            elseif ($control -is [System.Windows.Forms.ComboBox]) {
                $control.BackColor = $KcmSurface2
                $control.ForeColor = $KcmText
                $control.FlatStyle = [System.Windows.Forms.FlatStyle]::Flat
            }
            elseif ($control -is [System.Windows.Forms.CheckBox] -or $control -is [System.Windows.Forms.RadioButton]) {
                $control.BackColor = [System.Drawing.Color]::Transparent
                $control.ForeColor = $KcmText
            }
            elseif ($control -is [System.Windows.Forms.Label]) {
                # ControlText belongs to SystemColors, not Color. Keep intentionally colored status labels intact.
                if ($control.ForeColor -eq [System.Drawing.SystemColors]::ControlText) {
                    $control.ForeColor = $KcmText
                }
                try { $control.BackColor = [System.Drawing.Color]::Transparent } catch {}
            }
            elseif ($control -is [System.Windows.Forms.GroupBox]) {
                $control.BackColor = $KcmPanel
                $control.ForeColor = $KcmText
            }
            elseif ($control -is [System.Windows.Forms.Panel] -or $control -is [System.Windows.Forms.TabPage]) {
                if ([string]$control.Tag -ne 'KcmPreserveBackColor') { $control.BackColor = $KcmPanel }
            }
        }
        catch {
            # A cosmetic styling failure is non-fatal by design.
        }

        try {
            if ($control.Controls.Count -gt 0 -and -not ($control -is [System.Windows.Forms.DataGridView])) {
                Apply-KcmTheme -Root $control
            }
        }
        catch {}
    }
}

function Apply-KcmFormChrome {
    param([Parameter(Mandatory)][System.Windows.Forms.Form]$Form)
    $Form.Add_Shown({ param($sender,$eventArgs) try { [KcmWindowStyle]::Apply($sender.Handle) } catch {} })
}
# -------------------------------------------------------

$DefaultRouterBaseUrl = 'http://192.168.1.1:8080/'
$HttpTimeoutSeconds = 10

function Normalize-KeeneticBaseUrl {
    param([Parameter(Mandatory)][string]$Value)

    $text = $Value.Trim()
    if ([string]::IsNullOrWhiteSpace($text)) {
        throw 'Введите адрес роутера.'
    }

    # Для удобства разрешаем ввод вида 192.168.1.1:8080 без схемы.
    if ($text -notmatch '^[A-Za-z][A-Za-z0-9+.-]*://') {
        $text = 'http://' + $text
    }

    $uri = $null
    if (-not [Uri]::TryCreate($text, [UriKind]::Absolute, [ref]$uri)) {
        throw 'Некорректный адрес роутера. Пример: http://192.168.1.1:8080/'
    }

    if ($uri.Scheme -ne 'http' -and $uri.Scheme -ne 'https') {
        throw 'Адрес должен начинаться с http:// или https://.'
    }

    if ([string]::IsNullOrWhiteSpace($uri.Host)) {
        throw 'В адресе роутера не найдено имя хоста или IP.'
    }

    if (($uri.AbsolutePath -ne '' -and $uri.AbsolutePath -ne '/') -or
        (-not [string]::IsNullOrWhiteSpace($uri.Query)) -or
        (-not [string]::IsNullOrWhiteSpace($uri.Fragment))) {
        throw 'Укажите только корневой адрес роутера без /auth, /rci и других путей.'
    }

    if ($uri.UserInfo) { throw 'Укажите логин и пароль отдельно от адреса роутера.' }
    $builder = [UriBuilder]::new($uri)
    $builder.Path = '/'
    $builder.Query = ''
    $builder.Fragment = ''
    return $builder.Uri.AbsoluteUri
}
$WireGuardInterfaceCandidates = 0..19 | ForEach-Object { 'Wireguard{0}' -f $_ }
$WireGuardRouteCountCacheSeconds = 60
$StatusWorkerPollSeconds = 5
$StatusWorkerRouteRefreshSeconds = 60
$RouteImportBatchSize = 950

$AppName = 'Keenetic Config Manager'
$AppUserModelId = 'Keenetic.Config.Manager'
[KeeneticWGUpdaterIdentity]::SetCurrentProcessExplicitAppUserModelID($AppUserModelId) | Out-Null

# Fully standalone storage. Nothing is read from or written to PC MultiTool.
$DataDir = Join-Path $env:LOCALAPPDATA 'KeeneticWGUpdater'
$CredentialPath = Join-Path $DataDir 'router-credential.xml'
$RouterUrlPath = Join-Path $DataDir 'router-url.txt'
$LogPath = Join-Path $DataDir 'wg-updater.log'
$WireGuardBackupDir = Join-Path $DataDir 'wireguard-backups'
$RouteBackupDir = Join-Path $DataDir 'route-backups'
$WireGuardRollbackDir = Join-Path $DataDir 'wireguard-rollback'
$WireGuardInterfaceCachePath = Join-Path $DataDir 'wireguard-interfaces.json'
$StatusWorkerRequestPath = Join-Path $DataDir 'status-worker-request.json'
$StatusWorkerResultPath = Join-Path $DataDir 'status-worker.json'
New-Item -ItemType Directory -Path $DataDir -Force | Out-Null
New-Item -ItemType Directory -Path $WireGuardBackupDir -Force | Out-Null
New-Item -ItemType Directory -Path $RouteBackupDir -Force | Out-Null
New-Item -ItemType Directory -Path $WireGuardRollbackDir -Force | Out-Null

$script:RouterBaseUrl = $DefaultRouterBaseUrl
if (Test-Path -LiteralPath $RouterUrlPath) {
    try {
        $savedRouterUrl = (Get-Content -LiteralPath $RouterUrlPath -Raw -ErrorAction Stop).Trim()
        if (-not [string]::IsNullOrWhiteSpace($savedRouterUrl)) {
            $script:RouterBaseUrl = Normalize-KeeneticBaseUrl -Value $savedRouterUrl
        }
    }
    catch {
        $script:RouterBaseUrl = $DefaultRouterBaseUrl
    }
}

$script:RciSession = $null
$script:Busy = $false
$script:LastEvent = 'Приложение запущено'
$script:LoadedWireGuardConfig = $null
$script:LoadedWireGuardConfigPath = $null
$script:WireGuardLastBackupPath = $null
$script:WireGuardRouteCountCache = @{}
$script:WireGuardRouteCountCacheAt = @{}
$script:StatusWorkerProcess = $null
$script:StatusWorkerRetryAt = [datetime]::MinValue
$script:KcmUiOperationActive = $false
$script:RouteManagerActive = $false

function Protect-KcmLogMessage {
    param([AllowEmptyString()][string]$Message)
    $safe=[regex]::Replace($Message,'(?i)("?(?:private[-_]?key|preshared[-_]?key|password|header[-_]?protection[-_]?key)"?\s*[:=]?\s*)("[^"]*"|[^\s;,}]+)','$1[REDACTED]')
    $safe = $safe -replace '(?i)http://[^/\s]+/[0-9a-f]{32}\.conf','[url]'
    return $safe -replace '(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{43}=', '[key]'
}

function Write-Log {
    param([Parameter(Mandatory)][string]$Message)

    $Message = Protect-KcmLogMessage $Message
    $script:LastEvent = $Message
    $line = '{0:yyyy-MM-dd HH:mm:ss}  {1}' -f (Get-Date), $Message
    Add-Content -LiteralPath $LogPath -Value $line -Encoding UTF8
}

function Get-PlainTextPassword {
    param([Parameter(Mandatory)][Security.SecureString]$SecureString)

    $bstr = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($SecureString)
    try {
        return [Runtime.InteropServices.Marshal]::PtrToStringBSTR($bstr)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($bstr)
    }
}

function Get-LowerHexHash {
    param(
        [Parameter(Mandatory)][ValidateSet('MD5','SHA256')][string]$Algorithm,
        [Parameter(Mandatory)][string]$Text
    )

    $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
    if ($Algorithm -eq 'MD5') {
        $hasher = [Security.Cryptography.MD5]::Create()
    }
    else {
        $hasher = [Security.Cryptography.SHA256]::Create()
    }

    try {
        return -join ($hasher.ComputeHash($bytes) | ForEach-Object {
            $_.ToString('x2')
        })
    }
    finally {
        $hasher.Dispose()
    }
}

function Get-ResponseHeader {
    param(
        [Parameter(Mandatory)][System.Net.Http.HttpResponseMessage]$Response,
        [Parameter(Mandatory)][string]$Name
    )

    try {
        return [string](($Response.Headers.GetValues($Name) | Select-Object -First 1))
    }
    catch {
        return $null
    }
}

function Close-KeeneticSession {
    if ($null -ne $script:RciSession) {
        try { $script:RciSession.Client.Dispose() } catch {}
        try { $script:RciSession.Handler.Dispose() } catch {}
        $script:RciSession = $null
    }
}

function Invoke-KcmNdw4Proof {
    param([hashtable]$Request)

    $helper = Join-Path $PSScriptRoot 'kcm-ndw4.exe'
    if (-not (Test-Path -LiteralPath $helper -PathType Leaf)) {
        throw 'Не удалось найти компонент входа NDW4. Загрузите исправную сборку Keenetic Config Manager.'
    }

    $file = [IO.File]::Open($helper,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::Read)
    $sha = [Security.Cryptography.SHA256]::Create()
    $process = $null
    try {
        $hash = [BitConverter]::ToString($sha.ComputeHash($file)).Replace('-','')
        if ($hash -ine '__KCM_HELPER_SHA256__') {
            throw 'Компонент входа NDW4 повреждён. Загрузите исправную сборку Keenetic Config Manager.'
        }
        $info = [Diagnostics.ProcessStartInfo]::new($helper)
        $info.UseShellExecute = $false
        $info.CreateNoWindow = $true
        $info.RedirectStandardInput = $true
        $info.RedirectStandardOutput = $true
        $info.RedirectStandardError = $true
        $process = [Diagnostics.Process]::Start($info)
        $resultTask = $process.StandardOutput.ReadToEndAsync()
        # Pass one ASCII line independently of the Windows console code page.
        $payloadBytes = [Text.Encoding]::UTF8.GetBytes(($Request | ConvertTo-Json -Compress))
        $lineBytes = [Text.Encoding]::ASCII.GetBytes([Convert]::ToBase64String($payloadBytes) + "`n")
        try {
            $inputStream = $process.StandardInput.BaseStream
            $inputStream.Write($lineBytes,0,$lineBytes.Length)
            $inputStream.Flush()
        }
        finally {
            [Array]::Clear($payloadBytes,0,$payloadBytes.Length)
            [Array]::Clear($lineBytes,0,$lineBytes.Length)
            $process.StandardInput.Close()
        }
        if (-not $resultTask.Wait(12000) -or -not $process.WaitForExit(1000)) {
            throw 'Время ожидания ответа компонента NDW4 истекло.'
        }
        if ($process.ExitCode -ne 0) {
            throw "Компонент NDW4 не смог вычислить подтверждение входа (код $($process.ExitCode))."
        }
        $json = $resultTask.GetAwaiter().GetResult()
        try { return ($json | ConvertFrom-Json -ErrorAction Stop) }
        catch { throw 'Помощник NDW4 вернул некорректный ответ.' }
    }
    finally {
        if ($null -ne $process) {
            try { if (-not $process.HasExited) { $process.Kill() } } catch {}
            $process.Dispose()
        }
        $sha.Dispose()
        $file.Dispose()
    }
}

function Invoke-KcmNdw4Exchange {
    param(
        [Net.Http.HttpClient]$Client,
        [string]$Endpoint,
        [hashtable]$Body,
        [int]$Phase
    )

    $content = [Net.Http.StringContent]::new(($Body | ConvertTo-Json -Compress),[Text.Encoding]::UTF8,'application/json')
    $response = $null
    try {
        $response = $Client.PostAsync($Endpoint,$content).GetAwaiter().GetResult()
        $status = [int]$response.StatusCode
        if ($Phase -eq 3) {
            if ($status -ne 200) { throw "Keenetic не завершил вход NDW4. HTTP $status." }
            return
        }
        $encoded = Get-ResponseHeader -Response $response -Name 'X-NDM-Data'
        if ($status -notin @(200,401) -or [string]::IsNullOrEmpty($encoded) -or $encoded.Length -gt 8192) {
            throw "Keenetic отклонил этап $Phase входа NDW4. HTTP $status."
        }
        try {
            $utf8 = [Text.UTF8Encoding]::new($false,$true)
            $data = $utf8.GetString([Convert]::FromBase64String($encoded)) | ConvertFrom-Json -ErrorAction Stop
        }
        catch { throw "Keenetic вернул неверный формат ответа на этапе $Phase входа NDW4." }
        if ($data -isnot [pscustomobject] -or
            (Get-NamedPropertyValue $data 'error') -or (Get-NamedPropertyValue $data 'e')) {
            throw "Keenetic отклонил этап $Phase входа NDW4."
        }
        return $data
    }
    finally {
        if ($null -ne $response) { $response.Dispose() }
        $content.Dispose()
    }
}

function Invoke-KcmNdw4SignIn {
    param(
        [Net.Http.HttpClient]$Client,
        [string]$Offer,
        [string]$Login,
        [string]$Password
    )

    if ($Offer -notmatch '(?:^|[\s,])endpoint="(?<path>/(?!/)[A-Za-z0-9._~/-]+)"(?:$|[\s,])') {
        throw 'Keenetic предложил NDW4 без допустимого пути входа.'
    }
    $endpoint = $Matches.path
    if ($endpoint -match '/\.{1,2}(?:/|$)') { throw 'Keenetic указал недопустимый путь входа NDW4.' }

    $nonceBytes = [byte[]]::new(16)
    $random = [Security.Cryptography.RandomNumberGenerator]::Create()
    try { $random.GetBytes($nonceBytes) } finally { $random.Dispose() }
    $clientNonce = [Convert]::ToBase64String($nonceBytes)
    $challenge = Invoke-KcmNdw4Exchange $Client $endpoint @{login=$Login;nonce=$clientNonce} 1

    $nonce = [string](Get-NamedPropertyValue $challenge 'nonce')
    $salt = [string](Get-NamedPropertyValue $challenge 'salt')
    $iterations = [string](Get-NamedPropertyValue $challenge 'iter')
    $memoryKiB = [string](Get-NamedPropertyValue $challenge 'memcost')
    if ($nonce.Length -le $clientNonce.Length -or $nonce.Length -gt 1024 -or
        -not $nonce.StartsWith($clientNonce,[StringComparison]::Ordinal) -or
        $salt -notmatch '^[A-Za-z0-9+/]{22}==$' -or
        $iterations -notmatch '^[0-9]{1,9}$' -or $memoryKiB -notmatch '^[0-9]{1,9}$' -or
        [int]$iterations -lt 1 -or [int]$iterations -gt 64 -or
        [int]$memoryKiB -lt 8 -or [int]$memoryKiB -gt 262144) {
        throw 'Keenetic вернул недопустимые параметры входа NDW4.'
    }

    $transcript = "login1=$Login,nonce1=$clientNonce;iter2=$iterations,memcost2=$memoryKiB,nonce2=$nonce,salt2=$salt;login3=$Login,nonce3=$nonce"
    $proof = Invoke-KcmNdw4Proof @{
        password=$Password
        salt=$salt
        iterations=[int]$iterations
        memoryKiB=[int]$memoryKiB
        authMessage=$transcript
    }
    $clientProof = [string](Get-NamedPropertyValue $proof 'proof')
    $expected = [string](Get-NamedPropertyValue $proof 'serverSignature')
    $signatureProof = [string](Get-NamedPropertyValue $proof 'signatureProof')
    $proofPattern = '^[A-Za-z0-9+/]{86}==$'
    if ($clientProof -notmatch $proofPattern -or $expected -notmatch $proofPattern -or $signatureProof -notmatch $proofPattern) {
        throw 'Помощник NDW4 вернул неверный формат подтверждения.'
    }

    $reply = Invoke-KcmNdw4Exchange $Client $endpoint @{login=$Login;nonce=$nonce;proof=$clientProof} 2
    $signature = [string](Get-NamedPropertyValue $reply 'signature')
    if ($signature.Length -ne $expected.Length) { throw 'Keenetic вернул неверную подпись входа NDW4.' }
    $difference = 0
    for ($i = 0; $i -lt $expected.Length; $i++) {
        $difference = $difference -bor ([int][char]$signature[$i] -bxor [int][char]$expected[$i])
    }
    if ($difference -ne 0) { throw 'Keenetic не подтвердил пароль при входе NDW4.' }

    Invoke-KcmNdw4Exchange $Client $endpoint @{login=$Login;nonce=$nonce;'signature-proof'=$signatureProof} 3
    $check = $Client.GetAsync('auth').GetAwaiter().GetResult()
    try {
        if ([int]$check.StatusCode -ne 200) {
            throw "Keenetic не подтвердил сессию NDW4. HTTP $([int]$check.StatusCode)."
        }
    }
    finally { $check.Dispose() }
}


function New-KeeneticSession {
    param(
        [System.Management.Automation.PSCredential]$Credential,
        [string]$BaseUrl
    )

    if ($null -eq $Credential) {
        if (-not (Test-Path -LiteralPath $RouterUrlPath) -or
            (Normalize-KeeneticBaseUrl (Get-Content -LiteralPath $RouterUrlPath -Raw -Encoding UTF8)) -ne $script:RouterBaseUrl) {
            throw 'Адрес роутера изменился или недоступен. Проверьте «Доступ Keenetic».'
        }
        if (-not (Test-Path -LiteralPath $CredentialPath)) {
            throw "Не сохранены учётные данные Keenetic. Нажмите «Доступ Keenetic»."
        }
        $Credential = Import-Clixml -LiteralPath $CredentialPath
    }

    if ([string]::IsNullOrWhiteSpace($BaseUrl)) {
        $BaseUrl = $script:RouterBaseUrl
    }
    $BaseUrl = Normalize-KeeneticBaseUrl -Value $BaseUrl

    $plainPassword = Get-PlainTextPassword -SecureString $Credential.Password

    $handler = [System.Net.Http.HttpClientHandler]::new()
    $handler.UseCookies = $true
    $handler.CookieContainer = [System.Net.CookieContainer]::new()
    $handler.AllowAutoRedirect = $false
    $handler.UseProxy = $false

    $client = [System.Net.Http.HttpClient]::new($handler)
    $client.BaseAddress = [Uri]$BaseUrl
    $client.Timeout = [TimeSpan]::FromSeconds($HttpTimeoutSeconds)

    $challengeResponse = $null
    $authResponse = $null
    try {
        $challengeResponse = $client.GetAsync('auth').GetAwaiter().GetResult()
        $status = [int]$challengeResponse.StatusCode

        if ($status -eq 200) {
            return [pscustomobject]@{ Client=$client; Handler=$handler; Method='Сессия Keenetic' }
        }
        if ($status -ge 300 -and $status -lt 400) {
            $location = $challengeResponse.Headers.Location
            if ($null -ne $location) {
                $destination = [Uri]::new($client.BaseAddress,$location)
                $path = $destination.AbsolutePath
                if ($path -notin @('/','/auth','/login','/dashboard','/wizards/initial-setup/login')) { $path = '' }
                if ($destination.Scheme -in @('http','https')) {
                    $target = '{0}://{1}{2}' -f $destination.Scheme,$destination.Authority,$path
                    throw "Keenetic перенаправляет /auth: HTTP $status → $target. Введите HTTPS-адрес админки без пути."
                }
            }
            throw "Keenetic перенаправляет /auth: HTTP $status. Проверьте адрес админки."
        }
        if ($status -ne 401) { throw "Неожиданный ответ /auth: HTTP $status." }

        $offers = $null
        if ($challengeResponse.Headers.TryGetValues('WWW-Authenticate',[ref]$offers)) {
            foreach ($offer in $offers) {
                if ($offer -match '(?:^|,)\s*x-ndw4-interactive\b(?<ndw4>.*?)(?=,\s*(?:x-ndw[0-9]+-interactive|Basic|Digest|Bearer)\b|$)') {
                    $parameters = $Matches.ndw4
                    $challengeResponse.Dispose()
                    $challengeResponse = $null
                    Invoke-KcmNdw4SignIn -Client $client -Offer $parameters -Login $Credential.UserName -Password $plainPassword
                    return [pscustomobject]@{ Client=$client; Handler=$handler; Method='NDW4' }
                }
            }
        }

        $realm = Get-ResponseHeader -Response $challengeResponse -Name 'X-NDM-Realm'
        $challenge = Get-ResponseHeader -Response $challengeResponse -Name 'X-NDM-Challenge'

        if ([string]::IsNullOrWhiteSpace($realm) -or
            [string]::IsNullOrWhiteSpace($challenge)) {
            throw 'Роутер не вернул X-NDM-Realm или X-NDM-Challenge.'
        }

        $md5 = Get-LowerHexHash `
            -Algorithm MD5 `
            -Text ('{0}:{1}:{2}' -f $Credential.UserName, $realm, $plainPassword)

        $sha256 = Get-LowerHexHash `
            -Algorithm SHA256 `
            -Text ($challenge + $md5)

        $authJson = @{
            login = $Credential.UserName
            password = $sha256
        } | ConvertTo-Json -Compress

        $authContent = [System.Net.Http.StringContent]::new(
            $authJson,
            [Text.Encoding]::UTF8,
            'application/json'
        )

        try {
            $authResponse = $client.PostAsync('auth',$authContent).GetAwaiter().GetResult()
        }
        finally {
            $authContent.Dispose()
        }

        if (-not $authResponse.IsSuccessStatusCode) {
            throw "Старый вход NDW2 отклонён: HTTP $([int]$authResponse.StatusCode). Keenetic не объявил NDW4."
        }

        return [pscustomobject]@{ Client=$client; Handler=$handler; Method='NDW2' }
    }
    catch {
        $client.Dispose()
        $handler.Dispose()
        throw
    }
    finally {
        if ($null -ne $challengeResponse) { $challengeResponse.Dispose() }
        if ($null -ne $authResponse) { $authResponse.Dispose() }
        $plainPassword = $null
    }
}

function Confirm-KcmKeeneticAccess {
    param([Net.Http.HttpClient]$Client)

    $response = $Client.GetAsync('rci/show/version').GetAwaiter().GetResult()
    try {
        if (-not $response.IsSuccessStatusCode) {
            throw "Запрос версии Keenetic после входа отклонён. HTTP $([int]$response.StatusCode)."
        }
        try {
            $body = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            $version = $body | ConvertFrom-Json -ErrorAction Stop
        }
        catch { throw 'Keenetic вернул некорректный ответ на проверку RCI.' }
        if ($version -isnot [pscustomobject] -or
            -not ((Get-NamedPropertyValue $version 'release') -or (Get-NamedPropertyValue $version 'model') -or
                  (Get-NamedPropertyValue $version 'ndm'))) {
            throw 'Keenetic не подтвердил доступ к RCI.'
        }
    }
    finally { $response.Dispose() }
}

function Get-KeeneticSession {
    if ($null -eq $script:RciSession) {
        $script:RciSession = New-KeeneticSession
    }
    return $script:RciSession
}

function Invoke-KeeneticRciOnce {
    param(
        [Parameter(Mandatory)][ValidateSet('GET','POST')][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        [object]$Body
    )

    $session = Get-KeeneticSession

    if ($Method -eq 'GET') {
        $response = $session.Client.GetAsync($Path).GetAwaiter().GetResult()
    }
    else {
        $json = if ($null -eq $Body) {
            '{}'
        }
        else {
            ConvertTo-Json -InputObject $Body -Depth 12 -Compress
        }

        $content = [System.Net.Http.StringContent]::new(
            $json,
            [Text.Encoding]::UTF8,
            'application/json'
        )

        try {
            $response = $session.Client.PostAsync(
                $Path,
                $content
            ).GetAwaiter().GetResult()
        }
        finally {
            $content.Dispose()
        }
    }

    return $response
}

function Invoke-KeeneticRci {
    param(
        [Parameter(Mandatory)][ValidateSet('GET','POST')][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        [object]$Body
    )

    $response = Invoke-KeeneticRciOnce -Method $Method -Path $Path -Body $Body

    if ([int]$response.StatusCode -eq 401) {
        $response.Dispose()
        Close-KeeneticSession
        $response = Invoke-KeeneticRciOnce -Method $Method -Path $Path -Body $Body
    }

    try {
        $text = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()

        if (-not $response.IsSuccessStatusCode) {
            throw (Protect-KcmLogMessage "RCI: $Method $Path -> HTTP $([int]$response.StatusCode). $text")
        }

        if ([string]::IsNullOrWhiteSpace($text)) {
            return $null
        }

        try {
            return $text | ConvertFrom-Json
        }
        catch {
            return $text
        }
    }
    finally {
        $response.Dispose()
    }
}

# ---------------- WIREGUARD / AMNEZIAWG ----------------
function Get-NamedPropertyValue {
    param(
        [object]$Object,
        [Parameter(Mandatory)][string]$Name,
        [switch]$NoEnumerate
    )

    if ($null -eq $Object) { return $null }

    if ($Object -is [System.Collections.IDictionary]) {
        foreach ($key in $Object.Keys) {
            if ([string]$key -ieq $Name) {
                if($NoEnumerate){return ,$Object[$key]}
                return $Object[$key]
            }
        }
        return $null
    }

    $property = $Object.PSObject.Properties |
        Where-Object { $_.Name -ieq $Name } |
        Select-Object -First 1

    if ($null -ne $property) {
        if($NoEnumerate){return ,$property.Value}
        return $property.Value
    }
    return $null
}

function Get-WireGuardConfigValue {
    param(
        [System.Collections.IDictionary]$Map,
        [Parameter(Mandatory)][string]$Name,
        [string]$Default = ''
    )

    if ($null -eq $Map) { return $Default }
    foreach ($key in $Map.Keys) {
        if ([string]$key -ieq $Name) { return [string]$Map[$key] }
    }
    return $Default
}

function Write-KcmProtectedText {
    param([Parameter(Mandatory)][string]$Path,[Parameter(Mandatory)][AllowEmptyString()][string]$Text)
    Add-Type -AssemblyName System.Security
    $bytes=[Text.Encoding]::UTF8.GetBytes($Text)
    try {
        $encrypted=[Security.Cryptography.ProtectedData]::Protect($bytes,$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
        $payload='KCM-DPAPI-1:'+[Convert]::ToBase64String($encrypted)
        $temporary=$Path+'.'+[Guid]::NewGuid().ToString('N')+'.tmp'
        try {
            [IO.File]::WriteAllText($temporary,$payload,[Text.UTF8Encoding]::new($false))
            if([IO.File]::Exists($Path)){[IO.File]::Replace($temporary,$Path,[NullString]::Value)}else{[IO.File]::Move($temporary,$Path)}
        } finally {if([IO.File]::Exists($temporary)){[IO.File]::Delete($temporary)}}
    } finally {[Array]::Clear($bytes,0,$bytes.Length)}
}

function Read-KcmProtectedText {
    param([Parameter(Mandatory)][string]$Path)
    $text=[IO.File]::ReadAllText($Path,[Text.Encoding]::UTF8)
    if(-not $text.StartsWith('KCM-DPAPI-1:')){return $text}
    Add-Type -AssemblyName System.Security
    $bytes=[Security.Cryptography.ProtectedData]::Unprotect([Convert]::FromBase64String($text.Substring('KCM-DPAPI-1:'.Length)),$null,[Security.Cryptography.DataProtectionScope]::CurrentUser)
    try {return [Text.Encoding]::UTF8.GetString($bytes)} finally {[Array]::Clear($bytes,0,$bytes.Length)}
}

function Assert-WireGuardKey {
    param([string]$Value,[string]$Name)
    try { $bytes=[Convert]::FromBase64String($Value) } catch { throw "Некорректный ${Name}: нужен 32-байтовый ключ в Base64." }
    if($bytes.Length -ne 32 -or [Convert]::ToBase64String($bytes) -cne $Value) { throw "Некорректный ${Name}: нужен 32-байтовый ключ в стандартной записи Base64." }
}

function Get-WireGuardPublicKey {
    param([Parameter(Mandatory)][string]$PrivateKey)
    Assert-WireGuardKey $PrivateKey 'PrivateKey'
    if(-not ('KcmWireGuard25519' -as [type])) {
        $numerics = if ($PSVersionTable.PSEdition -eq 'Core') { 'System.Runtime.Numerics' } else { 'System.Numerics' }
        Add-Type -ReferencedAssemblies $numerics -TypeDefinition @'
using System;
using System.Numerics;
public static class KcmWireGuard25519 {
    static readonly BigInteger P=(BigInteger.One<<255)-19;
    static BigInteger M(BigInteger x) { x%=P; return x.Sign<0?x+P:x; }
    public static byte[] Public(byte[] input) {
        byte[] k=(byte[])input.Clone(); k[0]&=248; k[31]&=127; k[31]|=64;
        BigInteger x1=9,x2=1,z2=0,x3=9,z3=1; int swap=0;
        for(int t=254;t>=0;t--) {
            int bit=(k[t>>3]>>(t&7))&1; swap^=bit;
            if(swap!=0) { BigInteger q=x2; x2=x3; x3=q; q=z2; z2=z3; z3=q; }
            swap=bit;
            BigInteger a=M(x2+z2),aa=M(a*a),b=M(x2-z2),bb=M(b*b),e=M(aa-bb);
            BigInteger c=M(x3+z3),d=M(x3-z3),da=M(d*a),cb=M(c*b);
            x3=M((da+cb)*(da+cb)); z3=M(x1*(da-cb)*(da-cb));
            x2=M(aa*bb); z2=M(e*(aa+121665*e));
        }
        if(swap!=0) { BigInteger q=x2; x2=x3; x3=q; q=z2; z2=z3; z3=q; }
        byte[] raw=M(x2*BigInteger.ModPow(z2,P-2,P)).ToByteArray(), result=new byte[32];
        Array.Copy(raw,result,Math.Min(32,raw.Length)); Array.Clear(k,0,k.Length); return result;
    }
}
'@
    }
    $bytes=[Convert]::FromBase64String($PrivateKey)
    try { return [Convert]::ToBase64String([KcmWireGuard25519]::Public($bytes)) }
    finally { [Array]::Clear($bytes,0,$bytes.Length) }
}

function ConvertTo-WireGuardCidr {
    param([Parameter(Mandatory)][string]$Value,[switch]$Network)
    $p=if($Value.Contains(':')){Convert-Ipv6CidrToAddressPrefix $Value}else{Convert-Ipv4CidrToAddressMask $Value}
    $ip=[Net.IPAddress]::Parse($p.Address); $bytes=$ip.GetAddressBytes()
    if($Network) { for($i=0;$i -lt $bytes.Length;$i++){ $remaining=[Math]::Max(0,[Math]::Min(8,$p.Prefix-$i*8)); $bytes[$i]=$bytes[$i] -band (256-[Math]::Pow(2,8-$remaining)) }; $ip=[Net.IPAddress]::new([byte[]]$bytes) }
    return '{0}/{1}' -f $ip.ToString().ToLowerInvariant(),$p.Prefix
}

function Get-WireGuardImmutableConfig {
    param([Parameter(Mandatory)]$Config)
    return Read-WireGuardConfigText -Text ([string]$Config.RawText) -DisplayName ([string]$Config.FileName)
}

function Get-WireGuardAddressTokens {
    param($Nodes,[switch]$Network,[switch]$IPv6Interface,[string]$Source='адреса')
    if($null -eq $Nodes){return @()}
    $tokens=New-Object Collections.ArrayList
    $index=0
    foreach($node in @($Nodes)) {
        $index++
        $fields=@()
        try {
            $prefixValue=$null
            $maskValue=$null
            $block=$null
            if($node -is [string]) {
                $address=$node
            } elseif($node -is [Collections.IDictionary] -or $node -is [pscustomobject]) {
                $fields=if($node -is [Collections.IDictionary]){@($node.Keys)}else{@($node.PSObject.Properties | ForEach-Object {$_.Name})}
                if($IPv6Interface -and @($fields).Count -eq 1 -and $fields -contains 'auto') {
                    # IPv6 autoconfiguration is a control record, not a static IP.
                    $auto=Get-NamedPropertyValue $node auto -NoEnumerate
                    if($auto -is [bool]){continue}
                    $autoFields=@()
                    if($auto -is [Collections.IDictionary]){$autoFields=@($auto.Keys)}
                    elseif($auto -is [pscustomobject]){$autoFields=@($auto.PSObject.Properties | ForEach-Object {$_.Name})}
                    else{throw 'Неизвестный формат IPv6 auto.'}
                    if($autoFields.Count -eq 0){continue}
                    if($autoFields.Count -eq 1 -and (Get-NamedPropertyValue $auto no -NoEnumerate) -is [bool]){continue}
                    throw 'Неизвестный формат IPv6 auto.'
                }
                $address=Get-NamedPropertyValue $node address -NoEnumerate
                $block=Get-NamedPropertyValue $node block -NoEnumerate
                if($null -ne $block) {
                    if($null -ne $address){throw 'Одновременно получены address и block.'}
                    $address=$block
                }
                $prefixValue=Get-NamedPropertyValue $node prefix-length -NoEnumerate
                $maskValue=Get-NamedPropertyValue $node mask -NoEnumerate
                if($fields -contains 'no') {
                    $no=Get-NamedPropertyValue $node no -NoEnumerate
                    if($no -isnot [bool]){throw 'Неизвестный формат признака удаления адреса.'}
                    if($no){throw 'Получена команда удаления адреса вместо настроенного адреса.'}
                }
            } else {throw 'Ожидался объект адреса или строка CIDR.'}

            if($address -isnot [string] -or [string]::IsNullOrWhiteSpace($address)){throw 'Не найден строковый address или block.'}
            $address=$address.Trim()
            $isIPv6=$address.Contains(':')
            if($IPv6Interface -and -not $isIPv6){throw 'В IPv6-настройках получен адрес другого семейства.'}
            if($null -ne $block -and -not $address.Contains('/')){throw 'В block отсутствует маска.'}
            $prefixes=New-Object Collections.ArrayList
            foreach($value in @($prefixValue,$maskValue)) {
                if($null -eq $value){continue}
                if($value -isnot [string] -and $value -isnot [int] -and $value -isnot [long]){throw 'Неизвестный формат маски адреса.'}
                $text=([string]$value).Trim()
                if($text -match '^/?\d{1,3}$') {
                    $prefix=[int]$text.TrimStart('/')
                } else {
                    if($isIPv6){throw 'Некорректная маска IPv6.'}
                    $prefix=Convert-Ipv4MaskToPrefix $text
                    if($null -eq $prefix -or $prefix -lt 0){throw 'Некорректная маска IPv4.'}
                }
                [void]$prefixes.Add([int]$prefix)
            }
            if(-not $address.Contains('/')) {
                if($prefixes.Count -gt 0){$address="$address/$($prefixes[0])"}
                elseif($IPv6Interface){$address="$address/128"}
                else{throw 'Роутер не вернул префикс адреса.'}
            }
            $canonical=ConvertTo-WireGuardCidr $address -Network:$Network
            $actualPrefix=[int]($canonical.Split('/')[1])
            foreach($prefix in $prefixes){if($prefix -ne $actualPrefix){throw 'Маски адреса противоречат друг другу.'}}
            [void]$tokens.Add($canonical)
        } catch {
            $kind=if($null -eq $node){'null'}else{$node.GetType().Name}
            $shape=if(@($fields).Count -gt 0){'поля '+(@($fields | Sort-Object) -join ', ')}else{'тип '+$kind}
            throw "Не удалось прочитать $Source, запись $index ($shape): $($_.Exception.Message)"
        }
    }
    return @($tokens | Sort-Object -Unique)
}

function Get-WireGuardLivePublicKey {
    param([string]$InterfaceName,$RouterConfig)
    $wg=Get-NamedPropertyValue $RouterConfig wireguard
    $key=[string](Get-NamedPropertyValue $wg public-key)
    if(-not $key) { $show=Get-WireGuardShowInterface $InterfaceName; $key=[string](Get-NamedPropertyValue (Get-NamedPropertyValue $show wireguard) public-key) }
    if(-not $key){throw 'Роутер не вернул публичный ключ интерфейса. Проверить соответствие PrivateKey невозможно.'}
    Assert-WireGuardKey $key 'interface public-key'; return $key
}

function Get-WireGuardAllRouteLines {
    param([string]$Text)
    # A standalone disable belongs to the immediately preceding route record.
    # Sort complete records only: sorting disable as a separate line loses its owner.
    $records=New-Object Collections.ArrayList; $previous=$null
    foreach($raw in ($Text -split '\r?\n')) {
        $line=$raw.Trim()
        if(-not $line -or $line -match '^[#;]'){continue}
        if($line -match '^(ip|ipv6)\s+route\s+disable\s*$') {
            $family=$Matches[1].ToLowerInvariant()
            if($null -eq $previous -or $previous.Family -ne $family -or $previous.Disabled){throw 'Не удалось связать route disable с конкретным маршрутом. Сравнение маршрутов остановлено.'}
            $previous.Disabled=$true
            continue
        }
        $previous=$null
        if($line -match '^(ip|ipv6)\s+route\s+.+$') {
            $previous=[pscustomobject]@{Line=$line;Family=$Matches[1].ToLowerInvariant();Disabled=$false}
            [void]$records.Add($previous)
        }
    }
    return @($records | ForEach-Object {if($_.Disabled){$_.Line+"`n"+$_.Family+' route disable'}else{$_.Line}} | Sort-Object)
}

function Test-WireGuardConfiguredUp {
    param($RouterConfig,[string]$InterfaceName='')
    if($RouterConfig -isnot [Collections.IDictionary] -and $RouterConfig -isnot [pscustomobject]) {
        throw 'Роутер вернул неизвестный формат настроек интерфейса.'
    }
    $readDirective={
        param($Value)
        if($Value -is [bool]){return $Value}
        $count=-1
        if($Value -is [Collections.IDictionary]){$count=$Value.Count}
        elseif($Value -is [pscustomobject]){$count=@($Value.PSObject.Properties).Count}
        if($count -eq 0){return $true}
        $negated=Get-NamedPropertyValue $Value no -NoEnumerate
        if($count -eq 1 -and $negated -is [bool]){return (-not $negated)}
        throw 'Роутер вернул неизвестный формат административного состояния интерфейса. Изменения остановлены.'
    }
    $up=Get-NamedPropertyValue $RouterConfig up -NoEnumerate
    $down=Get-NamedPropertyValue $RouterConfig down -NoEnumerate
    $propertyNames=if($RouterConfig -is [Collections.IDictionary]){@($RouterConfig.Keys)}else{@($RouterConfig.PSObject.Properties | ForEach-Object {$_.Name})}
    if(($propertyNames -contains 'up' -and $null -eq $up) -or
       ($propertyNames -contains 'down' -and $null -eq $down)) {
        throw 'Роутер вернул пустое значение up/down. Состояние интерфейса не подтверждено.'
    }
    $states=New-Object Collections.ArrayList
    if($null -ne $up){[void]$states.Add((& $readDirective $up))}
    if($null -ne $down){[void]$states.Add((-not (& $readDirective $down)))}
    if($states.Count -eq 2 -and $states[0] -ne $states[1]){throw 'Роутер вернул противоречивые up/down. Изменения остановлены.'}
    if($states.Count -gt 0){return [bool]$states[0]}

    # Keenetic may omit both directives, especially after disabling a tunnel.
    # Read the configuration layer for this exact interface. Link and handshake
    # describe connectivity and cannot confirm administrative enablement.
    if($InterfaceName -match '^Wireguard\d+$') {
        $live=Get-WireGuardShowInterface -InterfaceName $InterfaceName
        $id=Get-NamedPropertyValue $live id -NoEnumerate
        $type=Get-NamedPropertyValue $live type -NoEnumerate
        if($id -isnot [string] -or $id -ine $InterfaceName -or
           $type -isnot [string] -or $type -ine 'Wireguard') {
            throw "Роутер не подтвердил идентификатор и тип интерфейса $InterfaceName при проверке состояния."
        }
        $summary=Get-NamedPropertyValue $live summary -NoEnumerate
        $layer=Get-NamedPropertyValue $summary layer -NoEnumerate
        $configured=Get-NamedPropertyValue $layer conf -NoEnumerate
        if($configured -is [string]) {
            if($configured -ieq 'disabled'){return $false}
            if($configured -ieq 'running'){return $true}
        }
        throw "Роутер не подтвердил включение или выключение $InterfaceName через summary.layer.conf."
    }
    throw 'Роутер не вернул настроенное состояние интерфейса. Обновление остановлено, чтобы не изменить включение туннеля.'
}

function Assert-WireGuardAdministrativeState {
    param([Parameter(Mandatory)][string]$InterfaceName,[Parameter(Mandatory)][bool]$ExpectedUp)
    for($attempt=0;$attempt -lt 3;$attempt++) {
        $observed=Get-WireGuardInterfaceConfig -InterfaceName $InterfaceName
        $actual=Test-WireGuardConfiguredUp -RouterConfig $observed -InterfaceName $InterfaceName
        if($actual -eq $ExpectedUp){return}
        if($attempt -lt 2){Start-Sleep -Milliseconds 200}
    }
    $state=if($ExpectedUp){'включение'}else{'выключение'}
    throw "Роутер подтвердил команду, но административное $state интерфейса не применилось. Запись конфигурации и сохранение остановлены."
}

function Get-WireGuardConfiguredListenPort {
    param([Parameter(Mandatory)]$RouterConfig)
    $wg=Get-NamedPropertyValue $RouterConfig wireguard -NoEnumerate
    $node=Get-NamedPropertyValue $wg listen-port -NoEnumerate
    # An absent configured port means automatic selection. Do not use the
    # runtime port: it can change while the configured value stays unset.
    if($null -eq $node) {
        $fields=if($wg -is [Collections.IDictionary]){@($wg.Keys)}elseif($wg -is [pscustomobject]){@($wg.PSObject.Properties | ForEach-Object {$_.Name})}else{@()}
        if($fields -contains 'listen-port'){throw 'Роутер вернул null вместо настроенного wireguard.listen-port.'}
        return $null
    }
    $value=$node
    if($node -is [Collections.IDictionary] -or $node -is [pscustomobject]) {
        $value=Get-NamedPropertyValue $node port -NoEnumerate
        $fields=if($node -is [Collections.IDictionary]){@($node.Keys)}else{@($node.PSObject.Properties | ForEach-Object {$_.Name})}
        if($fields -contains 'no') {
            $no=Get-NamedPropertyValue $node no -NoEnumerate
            if($no -isnot [bool] -or $no){throw 'В listen-port получена команда удаления или неизвестный формат вместо настроенного порта.'}
        }
    }
    if($value -isnot [string] -and $value -isnot [int] -and $value -isnot [long]){throw 'Роутер вернул неподдерживаемый формат wireguard.listen-port.'}
    $port=0
    if(-not [int]::TryParse(([string]$value),[ref]$port) -or $port -lt 0 -or $port -gt 65535){throw 'Роутер вернул некорректный wireguard.listen-port.'}
    return $port
}

function Complete-WireGuardSnapshot {
    param([Parameter(Mandatory)]$Config,[Parameter(Mandatory)]$RouterConfig)
    $target=Get-WireGuardImmutableConfig $Config
    foreach($field in @('MTU','ListenPort')) {
        if((Get-WireGuardConfigValue $target.Interface $field) -eq '') {
            $value=if($field -eq 'MTU'){Get-NamedPropertyValue (Get-NamedPropertyValue $RouterConfig ip) mtu}else{Get-WireGuardConfiguredListenPort $RouterConfig}
            if($field -eq 'ListenPort' -and $null -eq $value){continue}
            if($null -eq $value){throw "Роутер не вернул $field. Чтобы сохранить точное значение, укажите его в .conf."}
            $target.Interface[$field]=[string]$value
        }
    }
    # DNS is a separate router setting, not part of a tunnel update.
    $target.Interface.Remove('DNS')
    # Freeze inherited values into the same snapshot used for update and backup.
    $lines=New-Object Collections.ArrayList; [void]$lines.Add('[Interface]')
    foreach($key in @($target.Interface.Keys | Sort-Object)){[void]$lines.Add("$key = $($target.Interface[$key])")}
    [void]$lines.Add('[Peer]');foreach($key in @($target.Peers[0].Keys | Sort-Object)){[void]$lines.Add("$key = $($target.Peers[0][$key])")}
    return Read-WireGuardConfigText -Text ($lines -join "`n") -DisplayName $target.FileName
}

function Read-WireGuardConfigText {
    param([Parameter(Mandatory)][string]$Text,[string]$DisplayName='config.conf',[string]$Path='')
    $maps=@{Interface=@{};Peer=@{}}; $seen=@{}; $section=''
    $interfaceNames=@('PrivateKey','Address','DNS','MTU','ListenPort','Jc','Jmin','Jmax','S1','S2','S3','S4','H1','H2','H3','H4','I1','I2','I3','I4','I5','HeaderProtectionKey','ContentPaddingAddition','RekeyAfterTime','RekeyTimeout','RejectAfterTime','KeepaliveTimeout','MaxHandshakeAttempts','RandomTrailers','DisableCookies')
    $peerNames=@('PublicKey','PresharedKey','AllowedIPs','Endpoint','PersistentKeepalive')
    foreach($raw in ($Text -split '\r?\n')) {
        $line=$raw.Trim(); if(-not $line -or $line.StartsWith('#') -or $line.StartsWith(';')){continue}
        if($line -match '^\[\s*(Interface|Peer)\s*\]$') { $section=$Matches[1]; if($seen.ContainsKey($section)){throw 'Поддерживается ровно одна секция Interface и одна Peer.'}; $seen[$section]=$true; continue }
        if(-not $section -or $line.StartsWith('[') -or $line -notmatch '^([^=]+)=(.*)$') {throw 'Некорректная или неподдерживаемая строка конфигурации WireGuard.'}
        $name=$Matches[1].Trim(); $value=($Matches[2] -replace '\s+#.*$','').Trim()
        $names=if($section -eq 'Interface'){$interfaceNames}else{$peerNames}
        if($name -notin $names){throw "Неподдерживаемый параметр WireGuard: $name"}
        if($maps[$section].ContainsKey($name)){throw "Повторяющийся параметр WireGuard: $name"}
        if($value -match '[\x00-\x1f]'){throw 'Недопустимый управляющий символ в конфигурации.'}
        $canonicalName = $names | Where-Object { $_ -ieq $name } | Select-Object -First 1
        $maps[$section][$canonicalName]=$value
    }
    if(-not $seen.ContainsKey('Interface') -or -not $seen.ContainsKey('Peer')) {throw 'Нужна ровно одна секция Interface и одна Peer.'}
    $if=$maps.Interface; $peer=$maps.Peer
    Assert-WireGuardKey (Get-WireGuardConfigValue $if PrivateKey) PrivateKey
    Assert-WireGuardKey (Get-WireGuardConfigValue $peer PublicKey) PublicKey
    $psk=Get-WireGuardConfigValue $peer PresharedKey; if($psk){Assert-WireGuardKey $psk PresharedKey}
    foreach($field in @('Address','AllowedIPs')) {
        $map=if($field -eq 'Address'){$if}else{$peer}; $rawValue=Get-WireGuardConfigValue $map $field
        $items=@($rawValue -split ',' | ForEach-Object {$_.Trim()} | Where-Object {$_})
        if($items.Count -ne @($rawValue -split ',').Count){throw "Пустой адрес в $field."}
        if(-not $items.Count){throw "Обязательный параметр отсутствует: $field."}
        foreach($item in $items){ConvertTo-WireGuardCidr $item | Out-Null}
        if($field -eq 'Address' -and @($items | Where-Object {-not $_.Contains(':')}).Count -gt 1){throw 'Несколько IPv4-адресов интерфейса не поддерживаются. Обновление остановлено, чтобы не потерять адреса.'}
    }
    foreach($rule in @(@('MTU',576,9000),@('ListenPort',0,65535))) {
        $value=Get-WireGuardConfigValue $if $rule[0]; $n=0
        if($value -and ($value -notmatch '^[0-9]{1,5}$' -or -not [int]::TryParse($value,[ref]$n) -or $n -lt $rule[1] -or $n -gt $rule[2])){throw "Некорректный параметр $($rule[0])."}
    }
    $ka=Get-WireGuardConfigValue $peer PersistentKeepalive; $n=0
    if($ka -and (-not [int]::TryParse($ka,[ref]$n) -or $n -lt 0 -or $n -gt 65535)){throw 'Некорректный PersistentKeepalive.'}
    $endpoint=Get-WireGuardConfigValue $peer Endpoint
    if($endpoint) { $endpointUri=$null; if(-not [Uri]::TryCreate(('https://'+$endpoint),[UriKind]::Absolute,[ref]$endpointUri) -or $endpointUri.Port -lt 1 -or $endpointUri.UserInfo -or $endpointUri.AbsolutePath -ne '/' -or $endpointUri.Query -or $endpointUri.Fragment -or $endpoint -notmatch ':\d+$'){throw 'Некорректный Endpoint: нужен адрес сервера и порт.'} }
    $awg3=@('HeaderProtectionKey','ContentPaddingAddition','RekeyAfterTime','RekeyTimeout','RejectAfterTime','KeepaliveTimeout','MaxHandshakeAttempts','RandomTrailers','DisableCookies')
    $is3=@($awg3 | Where-Object {Get-WireGuardConfigValue $if $_}).Count -gt 0
    $is2=@(@('S3','S4','I1','I2','I3','I4','I5') | Where-Object {Get-WireGuardConfigValue $if $_}).Count -gt 0
    foreach($h in @('H1','H2','H3','H4')){if((Get-WireGuardConfigValue $if $h) -match '^\s*\d+\s*-\s*\d+\s*$'){$is2=$true}}
    $isAwg=$is3 -or $is2 -or @(@('Jc','Jmin','Jmax','S1','S2','H1','H2','H3','H4')|Where-Object {Get-WireGuardConfigValue $if $_}).Count -gt 0
    $warnings=New-Object Collections.ArrayList
    if($isAwg){
        foreach($scalar in @('Jc','Jmin','Jmax','S1','S2','S3','S4')){
            if((Get-WireGuardConfigValue $if $scalar) -match '^-?\d+\s*-\s*-?\d+$'){
                throw "Для $scalar требуется одно число. Диапазон нельзя записать без изменения параметров."
            }
        }
    }
    if($is3){New-Awg3AscBody -InterfaceMap $if -Warnings $warnings | Out-Null}
    elseif($is2){New-Awg2AscBody -InterfaceMap $if -Warnings $warnings | Out-Null}
    elseif($isAwg){New-AwgAscCommand -InterfaceName Wireguard0 -InterfaceMap $if -Extended $false -Warnings $warnings | Out-Null}
    return [pscustomobject]@{Path=$Path;FileName=$DisplayName;RawText=$Text;Interface=$if;Peers=@($peer);IsAmnezia=$isAwg;IsAmnezia2=$is2;IsAmnezia3=$is3}
}

function Read-WireGuardConfigFile {
    param([Parameter(Mandatory)][string]$Path)

    if (-not (Test-Path -LiteralPath $Path)) { throw "Файл не найден: $Path" }
    $text = [IO.File]::ReadAllText($Path, [Text.Encoding]::UTF8)
    return Read-WireGuardConfigText -Text $text -DisplayName ([IO.Path]::GetFileName($Path)) -Path $Path
}

function Convert-Ipv4PrefixToMask {
    param([Parameter(Mandatory)][ValidateRange(0,32)][int]$Prefix)

    $mask = [uint32]0
    if ($Prefix -gt 0) { $mask = [uint32]::MaxValue -shl (32 - $Prefix) }

    return ('{0}.{1}.{2}.{3}' -f `
        (($mask -shr 24) -band 255),
        (($mask -shr 16) -band 255),
        (($mask -shr 8) -band 255),
        ($mask -band 255))
}

function Convert-Ipv4CidrToAddressMask {
    param([Parameter(Mandatory)][string]$Cidr)

    $parts = $Cidr.Trim() -split '/', 2
    $ip = $parts[0].Trim()
    $parsed = $null
    if (-not [Net.IPAddress]::TryParse($ip, [ref]$parsed) -or
        $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetwork) {
        throw "Некорректный IPv4: $Cidr"
    }

    $prefix = 32
    if ($parts.Count -eq 2) {
        if (-not [int]::TryParse($parts[1].Trim(), [ref]$prefix) -or $prefix -lt 0 -or $prefix -gt 32) {
            throw "Некорректный IPv4 prefix: $Cidr"
        }
    }

    return [pscustomobject]@{
        Address = $ip
        Prefix = $prefix
        Mask = Convert-Ipv4PrefixToMask -Prefix $prefix
    }
}

function Convert-Ipv6CidrToAddressPrefix {
    param([Parameter(Mandatory)][string]$Cidr)

    $parts = $Cidr.Trim() -split '/', 2
    $ip = $parts[0].Trim()
    $parsed = $null
    if (-not [Net.IPAddress]::TryParse($ip, [ref]$parsed) -or
        $parsed.AddressFamily -ne [Net.Sockets.AddressFamily]::InterNetworkV6) {
        throw "Некорректный IPv6: $Cidr"
    }

    $prefix = 128
    if ($parts.Count -eq 2) {
        if (-not [int]::TryParse($parts[1].Trim(), [ref]$prefix) -or $prefix -lt 0 -or $prefix -gt 128) {
            throw "Некорректный IPv6 prefix: $Cidr"
        }
    }

    return [pscustomobject]@{ Address = $ip; Prefix = $prefix }
}

function Quote-KeeneticCliArgument {
    param([AllowEmptyString()][string]$Value)
    if ($null -eq $Value) { $Value = '' }
    $escaped = $Value.Replace('\', '\\').Replace('"', '\"')
    return '"' + $escaped + '"'
}

function Assert-KeeneticRciResult {
    param(
        [object]$Result,
        [Parameter(Mandatory)][string]$Description
    )

    if ($null -eq $Result) { return }
    $json = $Result | ConvertTo-Json -Depth 30 -Compress
    if ($json -match '(?i)"status"\s*:\s*"error"' -or
        $json -match '(?i)"ndmErrors"\s*:' -or
        $json -match '(?i)"error"\s*:\s*"') {
        throw (Protect-KcmLogMessage "Keenetic отклонил операцию ($Description): $json")
    }
}

function Assert-KeeneticCliResult {
    param(
        [object]$Result,
        [Parameter(Mandatory)][string]$CommandDescription
    )
    Assert-KeeneticRciResult -Result $Result -Description $CommandDescription
}

function Invoke-KeeneticCliCommand {
    param(
        [Parameter(Mandatory)][string]$Command,
        [Parameter(Mandatory)][string]$Description
    )

    $result = Invoke-KeeneticRci -Method POST -Path 'rci/parse' -Body $Command
    Assert-KeeneticCliResult -Result $result -CommandDescription $Description
    return $result
}

function Invoke-KeeneticRciChecked {
    param(
        [Parameter(Mandatory)][ValidateSet('GET','POST')][string]$Method,
        [Parameter(Mandatory)][string]$Path,
        [object]$Body,
        [Parameter(Mandatory)][string]$Description
    )

    $result = Invoke-KeeneticRci -Method $Method -Path $Path -Body $Body
    Assert-KeeneticRciResult -Result $result -Description $Description
    return $result
}

function Invoke-KeeneticTextGetOnce {
    param([Parameter(Mandatory)][string]$Path)
    $session = Get-KeeneticSession
    return $session.Client.GetAsync($Path).GetAwaiter().GetResult()
}

function Invoke-KeeneticTextGet {
    param([Parameter(Mandatory)][string]$Path)

    $response = Invoke-KeeneticTextGetOnce -Path $Path
    if ([int]$response.StatusCode -eq 401) {
        $response.Dispose()
        Close-KeeneticSession
        $response = Invoke-KeeneticTextGetOnce -Path $Path
    }

    try {
        $text = $response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
        if (-not $response.IsSuccessStatusCode) {
            throw "GET $Path -> HTTP $([int]$response.StatusCode)."
        }
        return $text
    }
    finally { $response.Dispose() }
}

function Get-WireGuardInterfaceConfig {
    param([Parameter(Mandatory)][string]$InterfaceName)
    return Invoke-KeeneticRci -Method GET -Path ("rci/interface/{0}" -f $InterfaceName)
}

function Get-WireGuardPeerList {
    param([object]$Config)
    $wireguard = Get-NamedPropertyValue -Object $Config -Name 'wireguard'
    if ($null -eq $wireguard) { return @() }
    $peer = Get-NamedPropertyValue -Object $wireguard -Name 'peer'
    if ($null -eq $peer) { return @() }
    return @($peer)
}

function Get-WireGuardPeerKeysFromRouterConfig {
    param([object]$Config)
    $keys = New-Object System.Collections.ArrayList
    foreach ($item in (Get-WireGuardPeerList -Config $Config)) {
        if ($null -eq $item) { continue }
        $key = Get-NamedPropertyValue -Object $item -Name 'key'
        if ([string]::IsNullOrWhiteSpace([string]$key)) {
            $key = Get-NamedPropertyValue -Object $item -Name 'public-key'
        }
        if (-not [string]::IsNullOrWhiteSpace([string]$key) -and -not $keys.Contains([string]$key)) {
            [void]$keys.Add([string]$key)
        }
    }
    return @($keys)
}

function Find-WireGuardPeerByKey {
    param($Config,[Parameter(Mandatory)][string]$Key)
    foreach($peer in (Get-WireGuardPeerList $Config)) { $k=[string](Get-NamedPropertyValue $peer key); if(-not $k){$k=[string](Get-NamedPropertyValue $peer public-key)}; if($k -ceq $Key){return $peer} }
    return $null
}

function Get-WireGuardInterfaceNames {
    param([string]$PreferredInterface = '')

    # Read the list and the selected interface's route count from one snapshot.
    # A failed login or transport error must never trigger a full interface scan.
    $running = ''
    try {
        $running = Invoke-KeeneticTextGet -Path 'ci/running-config.txt'
    }
    catch {
        if ($_.Exception.Message -notmatch '\bHTTP\s+404\b') { throw }
    }
    if ($running -match '(?im)^[ \t]*interface[ \t]+\S') {
        $found = @{}
        foreach ($m in [regex]::Matches($running, '(?im)^[ \t]*interface[ \t]+(Wireguard\d+)(?=\s|$)')) {
            $found[$m.Groups[1].Value] = $true
        }
        $names = @($WireGuardInterfaceCandidates | Where-Object { $found.ContainsKey($_) })
        if ($names.Count -gt 0 -and $PSBoundParameters.ContainsKey('PreferredInterface')) {
            $selected = if ($PreferredInterface -in $names) { $PreferredInterface } else { $names[0] }
            $script:WireGuardRouteCountCache[$selected] = @(Get-WireGuardRouteLines -ConfigText $running -InterfaceName $selected).Count
            $script:WireGuardRouteCountCacheAt[$selected] = Get-Date
        }
        return $names
    }

    # Older firmware may not expose the text endpoint.
    foreach ($name in $WireGuardInterfaceCandidates) {
        try {
            $config = Get-WireGuardInterfaceConfig -InterfaceName $name
            if ($null -ne $config -and $config -isnot [string] -and @($config).Count -gt 0) { $name }
        }
        catch {
            if ($_.Exception.Message -notmatch '\bHTTP\s+(400|404)\b') { throw }
        }
    }
}

function Protect-WireGuardText {
    param([Parameter(Mandatory)][string]$Text)
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
    return [Security.Cryptography.ProtectedData]::Protect(
        $bytes,
        $null,
        [Security.Cryptography.DataProtectionScope]::CurrentUser
    )
}

function Unprotect-WireGuardText {
    param([Parameter(Mandatory)][byte[]]$Bytes)
    $plain = [Security.Cryptography.ProtectedData]::Unprotect(
        $Bytes,
        $null,
        [Security.Cryptography.DataProtectionScope]::CurrentUser
    )
    return [Text.Encoding]::UTF8.GetString($plain)
}

function Get-WireGuardBaselinePath {
    param([Parameter(Mandatory)][string]$InterfaceName)
    return Join-Path $WireGuardRollbackDir ("{0}-current.dpapi" -f $InterfaceName)
}

function Get-WireGuardBaselineRouterPath {
    param([Parameter(Mandatory)][string]$InterfaceName)
    return Join-Path $WireGuardRollbackDir ("{0}-router-url.txt" -f $InterfaceName)
}

function Test-WireGuardBaselineRouterMatch {
    param([Parameter(Mandatory)][string]$InterfaceName)

    $markerPath = Get-WireGuardBaselineRouterPath -InterfaceName $InterfaceName
    if (-not (Test-Path -LiteralPath $markerPath -PathType Leaf)) { return $false }

    try {
        $savedUrl = Normalize-KeeneticBaseUrl -Value (Get-Content -LiteralPath $markerPath -Raw -ErrorAction Stop)
        $currentUrl = Normalize-KeeneticBaseUrl -Value $script:RouterBaseUrl
        return $savedUrl -eq $currentUrl
    }
    catch { return $false }
}

function Save-WireGuardBaselineConfig {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][object]$Config
    )

    if ([string]::IsNullOrWhiteSpace([string]$Config.RawText)) {
        throw 'В загруженном конфиге нет исходного текста.'
    }

    $path = Get-WireGuardBaselinePath -InterfaceName $InterfaceName
    $protected = Protect-WireGuardText -Text ([string]$Config.RawText)
    [IO.File]::WriteAllBytes($path, $protected)
    Set-Content -LiteralPath (Get-WireGuardBaselineRouterPath -InterfaceName $InterfaceName) -Value $script:RouterBaseUrl -Encoding UTF8
    Write-Log "WireGuard: rollback-база $InterfaceName обновлена (DPAPI) для $($script:RouterBaseUrl)."
    return $path
}

function Get-WireGuardBaselineConfig {
    param([Parameter(Mandatory)][string]$InterfaceName)

    $path = Get-WireGuardBaselinePath -InterfaceName $InterfaceName
    if (-not (Test-Path -LiteralPath $path -PathType Leaf)) { return $null }
    if (-not (Test-WireGuardBaselineRouterMatch -InterfaceName $InterfaceName)) { return $null }
    $text = Unprotect-WireGuardText -Bytes ([IO.File]::ReadAllBytes($path))
    return Read-WireGuardConfigText -Text $text -DisplayName ("rollback-{0}.conf" -f $InterfaceName)
}

function Get-WireGuardRouteLines {
    param(
        [Parameter(Mandatory)][string]$ConfigText,
        [Parameter(Mandatory)][string]$InterfaceName
    )

    $escaped = [regex]::Escape($InterfaceName)
    return @(
        $ConfigText -split '\r?\n' |
            Where-Object {
                $_ -match '^\s*(?:ip|ipv6)\s+route\b' -and
                $_ -match ("(?i)\b{0}\b" -f $escaped)
            } |
            ForEach-Object { $_.Trim() } |
            Sort-Object
    )
}

function Get-WireGuardCurrentRouteCount {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [switch]$Force
    )

    if ($InterfaceName -notmatch '^Wireguard\d+$') {
        throw "Некорректное имя интерфейса: $InterfaceName"
    }

    $now = Get-Date
    if (-not $Force -and
        $script:WireGuardRouteCountCache.ContainsKey($InterfaceName) -and
        $script:WireGuardRouteCountCacheAt.ContainsKey($InterfaceName)) {
        $ageSeconds = ($now - [datetime]$script:WireGuardRouteCountCacheAt[$InterfaceName]).TotalSeconds
        if ($ageSeconds -lt $WireGuardRouteCountCacheSeconds) {
            return [int]$script:WireGuardRouteCountCache[$InterfaceName]
        }
    }

    $runningText = Invoke-KeeneticTextGet -Path 'ci/running-config.txt'
    if ([string]::IsNullOrWhiteSpace($runningText) -or $runningText.Length -lt 200) {
        throw 'Keenetic вернул подозрительно пустой running-config при подсчёте маршрутов.'
    }

    $count = @(Get-WireGuardRouteLines -ConfigText $runningText -InterfaceName $InterfaceName).Count
    $script:WireGuardRouteCountCache[$InterfaceName] = [int]$count
    $script:WireGuardRouteCountCacheAt[$InterfaceName] = $now
    return [int]$count
}

function Get-TextSha256 {
    param([Parameter(Mandatory)][string]$Text)
    $bytes = [Text.Encoding]::UTF8.GetBytes($Text)
    $sha = [Security.Cryptography.SHA256]::Create()
    try { return -join ($sha.ComputeHash($bytes) | ForEach-Object { $_.ToString('x2') }) }
    finally { $sha.Dispose() }
}

function Save-WireGuardSafetyBackup {
    param([Parameter(Mandatory)][string]$InterfaceName,[Parameter(Mandatory)]$RouterConfig,$BaselineConfig,[ValidateSet('update','rollback')][string]$Operation='update')
    $stamp=Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $folder=Join-Path $WireGuardBackupDir ("$stamp-$InterfaceName")
    if(Test-Path -LiteralPath $folder){throw 'Папка резервной копии с таким именем уже существует. Повторите попытку; изменения ещё не начаты.'}
    [IO.Directory]::CreateDirectory($folder)|Out-Null
    $startup=Invoke-KeeneticTextGet 'ci/startup-config.txt';$running=Invoke-KeeneticTextGet 'ci/running-config.txt'
    if([string]::IsNullOrWhiteSpace($startup) -or $startup.Length -lt 200 -or [string]::IsNullOrWhiteSpace($running) -or $running.Length -lt 200){throw 'Роутер вернул неполную резервную конфигурацию. Изменения запрещены.'}
    $startupPath=Join-Path $folder 'startup-config.txt'
    Write-KcmProtectedText -Path $startupPath -Text $startup
    Write-KcmProtectedText -Path (Join-Path $folder 'running-config-before.txt') -Text $running
    Write-KcmProtectedText -Path (Join-Path $folder "$InterfaceName-before.json") -Text ($RouterConfig | ConvertTo-Json -Depth 40)
    $routes=@(Get-WireGuardRouteLines $running $InterfaceName); $allRoutes=@(Get-WireGuardAllRouteLines $running)
    [IO.File]::WriteAllLines((Join-Path $folder "$InterfaceName-routes-before.txt"),[string[]]$routes,[Text.Encoding]::UTF8)
    $baselineFile=$null
    if($null -ne $BaselineConfig) {
        # Encrypt the validated in-memory snapshot, not a file which may have changed.
        $baselineFile="$InterfaceName-rollback.dpapi"
        [IO.File]::WriteAllBytes((Join-Path $folder $baselineFile),(Protect-WireGuardText ([string]$BaselineConfig.RawText)))
    }
    $meta=[ordered]@{version='2.1.0';created=(Get-Date).ToString('o');router_url=$script:RouterBaseUrl;interface=$InterfaceName;operation=$Operation;result='pending';startup_sha256=(Get-TextSha256 $startup);running_sha256=(Get-TextSha256 $running);route_count=$routes.Count;baseline_file=$baselineFile;protected_config=$true}
    $meta|ConvertTo-Json -Depth 8|Set-Content -LiteralPath (Join-Path $folder 'backup-meta.json') -Encoding UTF8
    $script:WireGuardLastBackupPath=$folder
    return [pscustomobject]@{Folder=$folder;StartupPath=$startupPath;RunningBefore=$running;RoutesBefore=$routes;AllRoutesBefore=$allRoutes}
}


function Update-WireGuardBackupMeta {
    param(
        [Parameter(Mandatory)][string]$Folder,
        [hashtable]$Values
    )

    $metaPath = Join-Path $Folder 'backup-meta.json'
    if (-not (Test-Path -LiteralPath $metaPath -PathType Leaf)) { return }

    try {
        $meta = Get-Content -LiteralPath $metaPath -Raw -Encoding UTF8 | ConvertFrom-Json
        foreach ($name in $Values.Keys) {
            $meta | Add-Member -NotePropertyName $name -NotePropertyValue $Values[$name] -Force
        }
        $meta | ConvertTo-Json -Depth 8 | Set-Content -LiteralPath $metaPath -Encoding UTF8
    }
    catch {
        Write-Log "WireGuard: не удалось обновить metadata бэкапа ${Folder}: $($_.Exception.Message)"
    }
}

function Mark-WireGuardSafetyBackupSuccess {
    param(
        [Parameter(Mandatory)][string]$Folder,
        [Parameter(Mandatory)][ValidateSet('update','rollback')][string]$Operation
    )
    Update-WireGuardBackupMeta -Folder $Folder -Values @{
        operation = $Operation
        result = 'success'
        completed = (Get-Date).ToString('o')
    }
}

function Mark-WireGuardUpdateBackupRolledBack {
    param([Parameter(Mandatory)][string]$Folder)
    Update-WireGuardBackupMeta -Folder $Folder -Values @{
        rolled_back = $true
        rolled_back_at = (Get-Date).ToString('o')
    }
}

function Get-LatestWireGuardSuccessfulUpdateBackup {
    param([Parameter(Mandatory)][string]$InterfaceName)
    if(-not (Test-Path -LiteralPath $WireGuardBackupDir -PathType Container)){return $null}
    $folders=@(Get-ChildItem -LiteralPath $WireGuardBackupDir -Directory|Where-Object {$_.Name -match ('-'+[regex]::Escape($InterfaceName)+'$')}|Sort-Object Name -Descending)
    foreach($folder in $folders) {
        $metaPath=Join-Path $folder.FullName 'backup-meta.json'
        if(-not(Test-Path -LiteralPath $metaPath)){return $null}
        try {$meta=Get-Content -LiteralPath $metaPath -Raw -Encoding UTF8|ConvertFrom-Json}catch{return $null}
        $url=[string](Get-NamedPropertyValue $meta router_url)
        try {if(-not $url -or (Normalize-KeeneticBaseUrl $url) -ne (Normalize-KeeneticBaseUrl $script:RouterBaseUrl)){continue}}catch{continue}
        $operation=[string](Get-NamedPropertyValue $meta operation)
        if($operation -eq 'rollback'){continue}
        if($operation -ne 'update' -or [string](Get-NamedPropertyValue $meta result) -ne 'success'){return $null}
        $rolled=Get-NamedPropertyValue $meta rolled_back;if($rolled -eq $true -or [string]$rolled -match '^(true|1|yes)$'){return $null}
        $rollback=Join-Path $folder.FullName "$InterfaceName-rollback.dpapi"
        foreach($path in @($rollback,(Join-Path $folder.FullName 'running-config-after.txt'),(Join-Path $folder.FullName "$InterfaceName-routes-after.txt"))){if(-not(Test-Path -LiteralPath $path -PathType Leaf)){return $null}}
        return [pscustomobject]@{Folder=$folder.FullName;RollbackPath=$rollback;Created=$folder.CreationTime;RouteCount=(Get-NamedPropertyValue $meta route_count);Meta=$meta}
    }
    return $null
}

function Read-WireGuardDpapiConfig {
    param(
        [Parameter(Mandatory)][string]$Path,
        [Parameter(Mandatory)][string]$InterfaceName
    )
    if (-not (Test-Path -LiteralPath $Path -PathType Leaf)) { throw "DPAPI rollback-файл не найден: $Path" }
    $text = Unprotect-WireGuardText -Bytes ([IO.File]::ReadAllBytes($Path))
    return Read-WireGuardConfigText -Text $text -DisplayName ("rollback-last-update-{0}.conf" -f $InterfaceName)
}

function Get-WireGuardShowInterface {
    param([Parameter(Mandatory)][string]$InterfaceName)
    $result = $null
    try {
        $result = Invoke-KeeneticRci -Method GET -Path ("rci/show/interface/{0}" -f $InterfaceName)
    }
    catch {
        if ($_.Exception.Message -notmatch '\bHTTP\s+(400|404)\b') { throw }
        $result = Invoke-KeeneticRci -Method GET -Path ("rci/show/interface?name={0}" -f $InterfaceName)
    }

    # Некоторые RCI-варианты возвращают объект сразу, другие — обёртку { WireguardX: {...} }.
    $wrapped = Get-NamedPropertyValue -Object $result -Name $InterfaceName
    if ($null -ne $wrapped) { return $wrapped }
    return $result
}

function ConvertTo-KeeneticBoolean {
    param($Value)
    if ($Value -is [bool]) { return [bool]$Value }
    return ([string]$Value -match '^(?i:true|yes|1|up|online)$')
}

function Get-WireGuardRuntimeStatus {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [string]$PublicKey
    )

    $live = Get-WireGuardShowInterface -InterfaceName $InterfaceName
    $config = Get-WireGuardInterfaceConfig -InterfaceName $InterfaceName

    if ([string]::IsNullOrWhiteSpace($PublicKey)) {
        $keys = @(Get-WireGuardPeerKeysFromRouterConfig -Config $config)
        if ($keys.Count -gt 0) { $PublicKey = [string]$keys[0] }
    }

    $configuredPeer = $null
    if (-not [string]::IsNullOrWhiteSpace($PublicKey)) {
        $configuredPeer = Find-WireGuardPeerByKey -Config $config -Key $PublicKey
    }

    $endpoint = ''
    if ($null -ne $configuredPeer) {
        $endpointNode = Get-NamedPropertyValue -Object $configuredPeer -Name 'endpoint'
        $endpoint = [string](Get-NamedPropertyValue -Object $endpointNode -Name 'address')
    }

    $liveWg = Get-NamedPropertyValue -Object $live -Name 'wireguard'
    $livePeersNode = Get-NamedPropertyValue -Object $liveWg -Name 'peer'
    $livePeers = @()
    if ($null -ne $livePeersNode) { $livePeers = @($livePeersNode) }
    $livePeer = $null
    foreach ($candidate in $livePeers) {
        $candidateKey = [string](Get-NamedPropertyValue -Object $candidate -Name 'public-key')
        if ([string]::IsNullOrWhiteSpace($candidateKey)) {
            $candidateKey = [string](Get-NamedPropertyValue -Object $candidate -Name 'key')
        }
        if ([string]::IsNullOrWhiteSpace($PublicKey) -or $candidateKey -ceq $PublicKey) {
            $livePeer = $candidate
            if (-not [string]::IsNullOrWhiteSpace($PublicKey)) { break }
        }
    }

    $connected = ConvertTo-KeeneticBoolean (Get-NamedPropertyValue -Object $live -Name 'connected')
    $linkUp = ([string](Get-NamedPropertyValue -Object $live -Name 'link')) -eq 'up'
    $online = $false
    $hasHandshake = $false
    $lastHandshake = -1L
    $remoteEndpoint = ''
    $rxBytes = 0L
    $txBytes = 0L

    if ($null -ne $livePeer) {
        $online = ConvertTo-KeeneticBoolean (Get-NamedPropertyValue -Object $livePeer -Name 'online')
        $hsText = [string](Get-NamedPropertyValue -Object $livePeer -Name 'last-handshake')
        if (-not [string]::IsNullOrWhiteSpace($hsText)) {
            $parsedHs = 0L
            if ([int64]::TryParse($hsText, [ref]$parsedHs)) {
                $lastHandshake = $parsedHs
                # Keenetic: <=0 и >= Int32.MaxValue — служебные значения «рукопожатий ещё не было».
                $hasHandshake = ($parsedHs -gt 0 -and $parsedHs -lt [int64][int]::MaxValue)
            }
        }
        $remoteAddress = [string](Get-NamedPropertyValue -Object $livePeer -Name 'remote-endpoint-address')
        $remotePort = [string](Get-NamedPropertyValue -Object $livePeer -Name 'remote-port')
        if (-not [string]::IsNullOrWhiteSpace($remoteAddress) -and $remoteAddress -ne '0.0.0.0' -and $remoteAddress -ne '::') {
            $remoteEndpoint = if ([string]::IsNullOrWhiteSpace($remotePort)) { $remoteAddress } else { "${remoteAddress}:$remotePort" }
        }
        [void][int64]::TryParse([string](Get-NamedPropertyValue -Object $livePeer -Name 'rxbytes'), [ref]$rxBytes)
        [void][int64]::TryParse([string](Get-NamedPropertyValue -Object $livePeer -Name 'txbytes'), [ref]$txBytes)
    }

    if ([string]::IsNullOrWhiteSpace($endpoint)) { $endpoint = $remoteEndpoint }

    return [pscustomobject]@{
        Interface = $InterfaceName
        PublicKey = $PublicKey
        Connected = $connected
        LinkUp = $linkUp
        Online = $online
        HasHandshake = $hasHandshake
        LastHandshakeSeconds = $lastHandshake
        Endpoint = $endpoint
        RemoteEndpoint = $remoteEndpoint
        RxBytes = $rxBytes
        TxBytes = $txBytes
    }
}

function Format-WireGuardRuntimeStatus {
    param(
        [Parameter(Mandatory)][object]$Runtime,
        [int]$RouteCount = -1
    )

    $stateText = if ($Runtime.Online) { 'online ✓' } elseif ($Runtime.Connected -or $Runtime.LinkUp) { 'интерфейс поднят' } else { 'offline' }
    $handshakeText = if ($Runtime.Online -and $Runtime.HasHandshake) {
        "OK, $($Runtime.LastHandshakeSeconds) сек. назад"
    }
    elseif ($Runtime.HasHandshake) {
        "$($Runtime.LastHandshakeSeconds) сек. назад (peer offline)"
    }
    else { 'ещё нет / нет данных' }
    $routesText = if ($RouteCount -ge 0) { [string]$RouteCount } else { '—' }
    $endpointText = if ([string]::IsNullOrWhiteSpace([string]$Runtime.Endpoint)) { '—' } else { [string]$Runtime.Endpoint }

    return "$($Runtime.Interface): $stateText | Handshake: $handshakeText | Routes: $routesText`r`nEndpoint: $endpointText"
}

function Wait-WireGuardRuntimeStatus {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [string]$PublicKey,
        [int]$Attempts = 6
    )

    $last = $null
    for ($i = 0; $i -lt $Attempts; $i++) {
        try {
            $last = Get-WireGuardRuntimeStatus -InterfaceName $InterfaceName -PublicKey $PublicKey
            if ($last.Online -and $last.HasHandshake) { return $last }
        }
        catch {
            if ($i -eq ($Attempts - 1) -or $_.Exception.Message -match '(?i)HTTP (401|403|429)|NDW[24]') { throw }
        }
        if ($i -lt ($Attempts - 1)) {
            [System.Windows.Forms.Application]::DoEvents()
            Start-Sleep -Seconds 1
        }
    }
    return $last
}

function Update-WireGuardRuntimeStatusLabel {
    param([int]$RouteCount = -1)

    if ($null -eq $wireGuardStatusLabel -or $null -eq $wireGuardInterfaceCombo) { return }
    $interfaceName = [string]$wireGuardInterfaceCombo.SelectedItem
    if ([string]::IsNullOrWhiteSpace($interfaceName)) { return }

    try {
        $baseline = Get-WireGuardBaselineConfig -InterfaceName $interfaceName
        $key = ''
        if ($null -ne $baseline -and $baseline.Peers.Count -gt 0) {
            $key = Get-WireGuardConfigValue -Map $baseline.Peers[0] -Name 'PublicKey'
        }
        if ($RouteCount -lt 0) {
            try {
                $RouteCount = Get-WireGuardCurrentRouteCount -InterfaceName $interfaceName
            }
            catch {
                Write-Log "WireGuard: не удалось посчитать текущие маршруты ${interfaceName}: $($_.Exception.Message)"
            }
        }
        else {
            $script:WireGuardRouteCountCache[$interfaceName] = [int]$RouteCount
            $script:WireGuardRouteCountCacheAt[$interfaceName] = Get-Date
        }

        $runtime = Get-WireGuardRuntimeStatus -InterfaceName $interfaceName -PublicKey $key
        $wireGuardStatusLabel.Text = Format-WireGuardRuntimeStatus -Runtime $runtime -RouteCount $RouteCount
        if ($runtime.Online) { $wireGuardStatusLabel.ForeColor = $KcmGreen }
        elseif ($runtime.Connected -or $runtime.LinkUp) { $wireGuardStatusLabel.ForeColor = $KcmYellow }
        else { $wireGuardStatusLabel.ForeColor = $KcmRed }
    }
    catch {
        $wireGuardStatusLabel.Text = "Статус ${interfaceName}: $($_.Exception.Message)"
        $wireGuardStatusLabel.ForeColor = $KcmMuted
    }
}

function Get-ScalarAwgNumber {
    param(
        [Parameter(Mandatory)][string]$Name,
        [AllowEmptyString()][string]$Value,
        [System.Collections.ArrayList]$Warnings
    )

    if ([string]::IsNullOrWhiteSpace($Value)) { throw "В AmneziaWG отсутствует параметр $Name." }
    $trimmed = $Value.Trim()
    if ($trimmed -match '^(-?\d+)\s*-\s*(-?\d+)$') {
        $a = [int64]$matches[1]
        $b = [int64]$matches[2]
        $mid = [int64][Math]::Round(($a + $b) / 2.0)
        if ($null -ne $Warnings) { [void]$Warnings.Add("$Name=$trimmed -> выбран $mid (Keenetic ожидает одно число).") }
        return [string]$mid
    }
    $number = 0L
    if (-not [int64]::TryParse($trimmed, [ref]$number)) { throw "Параметр $Name должен быть числом: '$Value'." }
    return [string]$number
}

function Get-LegacyAwgHValue {
    param(
        [Parameter(Mandatory)][string]$Name,
        [Parameter(Mandatory)][string]$Value,
        [System.Collections.ArrayList]$Warnings
    )

    $trimmed = $Value.Trim()
    if ($trimmed -match '^(-?\d+)\s*-\s*(-?\d+)$') {
        $a = [int64]$matches[1]
        $b = [int64]$matches[2]
        $mid = [int64][Math]::Round(($a + $b) / 2.0)
        if ($null -ne $Warnings) { [void]$Warnings.Add("$Name=$trimmed -> legacy fallback использует $mid.") }
        return [string]$mid
    }
    return Get-ScalarAwgNumber -Name $Name -Value $trimmed -Warnings $Warnings
}

function Test-AwgExtendedFallbackSafe {
    param([System.Collections.IDictionary]$InterfaceMap)
    foreach ($name in @('S3','S4')) {
        $value = (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name).Trim()
        if (-not [string]::IsNullOrWhiteSpace($value) -and $value -ne '0') { return $false }
    }
    foreach ($name in @('I1','I2','I3','I4','I5')) {
        $value = (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name).Trim()
        if (-not [string]::IsNullOrWhiteSpace($value) -and $value -ne '0') { return $false }
    }
    return $true
}

function Convert-Awg3RangePair {
    param(
        [Parameter(Mandatory)][string]$Name,
        [AllowEmptyString()][string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return [pscustomobject]@{ Start = [int64]0; End = [int64]0 }
    }

    $trimmed = $Value.Trim()
    if ($trimmed -match '^(?i:off)$') {
        return [pscustomobject]@{ Start = [int64]0; End = [int64]0 }
    }
    $start = 0L
    $end = 0L

    if ($trimmed -match '^(\d+)\s*-\s*(\d+)$') {
        $start = [int64]$matches[1]
        $end = [int64]$matches[2]
    }
    elseif ($trimmed -match '^\d+$') {
        $start = [int64]$trimmed
        $end = $start
    }
    else {
        throw "Параметр $Name должен быть числом или диапазоном N-M: '$Value'."
    }

    if ($start -gt $end) { throw "Некорректный диапазон ${Name}: начало $start больше конца $end." }
    return [pscustomobject]@{ Start = $start; End = $end }
}

function Convert-Awg3SwitchToInt {
    param(
        [Parameter(Mandatory)][string]$Name,
        [AllowEmptyString()][string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) { return [int64]0 }
    switch -Regex ($Value.Trim()) {
        '^(?i:on|true|yes|1)$'  { return [int64]1 }
        '^(?i:off|false|no|0)$' { return [int64]0 }
        default { throw "Параметр $Name должен быть on/off или 1/0: '$Value'." }
    }
}

function Assert-Awg2HRangeLayout {
    param([Parameter(Mandatory)][System.Collections.IDictionary]$InterfaceMap)

    $ranges = @()
    foreach ($name in @('H1','H2','H3','H4')) {
        $raw = (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name).Trim()
        if ([string]::IsNullOrWhiteSpace($raw)) { throw "В AmneziaWG отсутствует параметр $name." }
        if ($raw -notmatch '^(\d+)(?:\s*-\s*(\d+))?$') {
            throw "Некорректный ${name}: '$raw'. Ожидается число или диапазон N-M."
        }
        $start = [uint64]$matches[1]
        $end = if ($matches[2]) { [uint64]$matches[2] } else { $start }
        if ($start -gt $end) { throw "Некорректный диапазон ${name}: $start-$end." }
        $ranges += [pscustomobject]@{ Name=$name; Start=$start; End=$end; Raw=($raw -replace '\s+','') }
    }

    for ($i=0; $i -lt $ranges.Count; $i++) {
        for ($j=$i+1; $j -lt $ranges.Count; $j++) {
            $a=$ranges[$i]; $b=$ranges[$j]
            if ($a.Start -le $b.End -and $b.Start -le $a.End) {
                throw "ASC 2.0 невалиден для Keenetic: диапазоны $($a.Name)=$($a.Raw) и $($b.Name)=$($b.Raw) пересекаются. Их нельзя менять только на клиенте — значения должны совпадать с сервером."
            }
        }
    }
}

function New-Awg2AscBody {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$InterfaceMap,
        [System.Collections.ArrayList]$Warnings
    )

    Assert-Awg2HRangeLayout -InterfaceMap $InterfaceMap

    # KeeneticOS 5.2 Alpha 11 хранит AWG 2.0 как structured wireguard.asc.
    # ВАЖНО: 3.x-поля намеренно НЕ добавляем. На 5.02.A.11 запись ASC без
    # 3.x-ключей означает явный downgrade 3.x -> 2.0.
    $asc = [ordered]@{}
    foreach ($name in @('Jc','Jmin','Jmax','S1','S2')) {
        $value = Get-ScalarAwgNumber -Name $name -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name) -Warnings $Warnings
        $asc[$name.ToLowerInvariant()] = [int64]$value
    }

    foreach ($name in @('H1','H2','H3','H4')) {
        $value = (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name).Trim()
        if ([string]::IsNullOrWhiteSpace($value)) { throw "В AmneziaWG отсутствует параметр $name." }
        if ($value -notmatch '^-?\d+(\s*-\s*-?\d+)?$') { throw "Некорректный ${name}: '$value'." }
        $asc[$name.ToLowerInvariant()] = ($value -replace '\s+', '')
    }

    foreach ($name in @('S3','S4')) {
        $raw = Get-WireGuardConfigValue -Map $InterfaceMap -Name $name -Default '0'
        if ([string]::IsNullOrWhiteSpace($raw)) { $raw = '0' }
        $value = Get-ScalarAwgNumber -Name $name -Value $raw -Warnings $Warnings
        $asc[$name.ToLowerInvariant()] = [int64]$value
    }

    foreach ($name in @('I1','I2','I3','I4','I5')) {
        $value = (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name).Trim()
        if ($value -eq '0') { $value = '' }
        $asc[$name.ToLowerInvariant()] = $value
    }

    if ($asc.Count -ne 16) { throw "Внутренняя ошибка ASC 2.0: сформировано $($asc.Count) полей вместо 16." }
    return $asc
}

function New-Awg3AscBody {
    param(
        [Parameter(Mandatory)][System.Collections.IDictionary]$InterfaceMap,
        [System.Collections.ArrayList]$Warnings
    )

    $asc = [ordered]@{}
    foreach ($name in @('Jc','Jmin','Jmax','S1','S2')) {
        $value = Get-ScalarAwgNumber -Name $name -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name) -Warnings $Warnings
        $asc[$name.ToLowerInvariant()] = [int64]$value
    }

    foreach ($name in @('H1','H2','H3','H4')) {
        $value = (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name).Trim()
        if ([string]::IsNullOrWhiteSpace($value)) { throw "В AmneziaWG отсутствует параметр $name." }
        if ($value -notmatch '^-?\d+(\s*-\s*-?\d+)?$') { throw "Некорректный ${name}: '$value'." }
        $asc[$name.ToLowerInvariant()] = ($value -replace '\s+', '')
    }

    foreach ($name in @('S3','S4')) {
        $raw = Get-WireGuardConfigValue -Map $InterfaceMap -Name $name -Default '0'
        if ([string]::IsNullOrWhiteSpace($raw)) { $raw = '0' }
        $value = Get-ScalarAwgNumber -Name $name -Value $raw -Warnings $Warnings
        $asc[$name.ToLowerInvariant()] = [int64]$value
    }

    foreach ($name in @('I1','I2','I3','I4','I5')) {
        $value = (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name).Trim()
        if ($value -eq '0') { $value = '' }
        $asc[$name.ToLowerInvariant()] = $value
    }

    $headerKey = (Get-WireGuardConfigValue -Map $InterfaceMap -Name 'HeaderProtectionKey').Trim()
    if (-not [string]::IsNullOrWhiteSpace($headerKey)) {
        try { $headerBytes = [Convert]::FromBase64String($headerKey) }
        catch { throw "HeaderProtectionKey должен быть корректным Base64-ключом." }
        if ($headerBytes.Length -ne 32) { throw "HeaderProtectionKey должен содержать 32 байта после Base64-декодирования." }
    }
    $asc['header-protection-key'] = $headerKey

    $rangeMap = [ordered]@{
        'ContentPaddingAddition' = 'content-padding-addition'
        'RekeyAfterTime' = 'rekey-after-time'
        'RekeyTimeout' = 'rekey-timeout'
        'RejectAfterTime' = 'reject-after-time'
        'KeepaliveTimeout' = 'keepalive-timeout'
        'MaxHandshakeAttempts' = 'max-handshake-attempts'
    }
    foreach ($configName in $rangeMap.Keys) {
        $pair = Convert-Awg3RangePair -Name $configName -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name $configName)
        $jsonBase = $rangeMap[$configName]
        $asc["$jsonBase-start"] = [int64]$pair.Start
        $asc["$jsonBase-end"] = [int64]$pair.End
    }

    $asc['random-trailers'] = Convert-Awg3SwitchToInt -Name 'RandomTrailers' -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name 'RandomTrailers')
    $asc['disable-cookies'] = Convert-Awg3SwitchToInt -Name 'DisableCookies' -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name 'DisableCookies')

    if ($asc.Count -ne 31) { throw "Внутренняя ошибка ASC 3.x: сформировано $($asc.Count) полей вместо 31." }
    return $asc
}

function Get-WireGuardAscFromRouterConfig {
    param([object]$RouterConfig)
    $wg = Get-NamedPropertyValue -Object $RouterConfig -Name 'wireguard'
    if ($null -eq $wg) { return $null }
    return Get-NamedPropertyValue -Object $wg -Name 'asc'
}

function Get-WireGuardAscLive {
    param([Parameter(Mandatory)][string]$InterfaceName)

    # Начиная с KeeneticOS 5.2 Alpha 11 ASC 3.x надёжнее проверять через running-config view.
    # На старых сборках/моделях этот путь может отсутствовать — тогда откатываемся к обычному RCI interface view.
    try {
        $direct = Invoke-KeeneticRci -Method GET -Path ("rci/show/rc/interface/{0}/wireguard/asc" -f $InterfaceName)
        if ($null -ne $direct) {
            # При запросе конечного узла Keenetic обычно возвращает сам объект asc.
            if ($null -ne (Get-NamedPropertyValue -Object $direct -Name 'jc') -or
                $null -ne (Get-NamedPropertyValue -Object $direct -Name 'header-protection-key')) {
                return $direct
            }

            # Запасные формы ответа: полный interface-объект либо обёртка interface -> <name>.
            $asc = Get-WireGuardAscFromRouterConfig -RouterConfig $direct
            if ($null -ne $asc) { return $asc }

            $interfaceRoot = Get-NamedPropertyValue -Object $direct -Name 'interface'
            if ($null -ne $interfaceRoot) {
                $named = Get-NamedPropertyValue -Object $interfaceRoot -Name $InterfaceName
                if ($null -ne $named) {
                    $asc = Get-WireGuardAscFromRouterConfig -RouterConfig $named
                    if ($null -ne $asc) { return $asc }
                }
            }
        }
    }
    catch {
        Write-Log "WireGuard: прямое чтение ASC $InterfaceName через show/rc недоступно, fallback: $($_.Exception.Message)"
    }

    $fallback = Get-WireGuardInterfaceConfig -InterfaceName $InterfaceName
    return Get-WireGuardAscFromRouterConfig -RouterConfig $fallback
}

function Convert-AwgAscCompareValue {
    param(
        [Parameter(Mandatory)][string]$Name,
        $Value,
        [switch]$MissingAsZero
    )

    $numericNames = @(
        'jc','jmin','jmax','s1','s2','s3','s4',
        'content-padding-addition-start','content-padding-addition-end',
        'rekey-after-time-start','rekey-after-time-end',
        'rekey-timeout-start','rekey-timeout-end',
        'reject-after-time-start','reject-after-time-end',
        'keepalive-timeout-start','keepalive-timeout-end',
        'max-handshake-attempts-start','max-handshake-attempts-end',
        'random-trailers','disable-cookies'
    )

    if ($numericNames -contains $Name.ToLowerInvariant()) {
        if ($null -eq $Value -or [string]::IsNullOrWhiteSpace([string]$Value)) {
            if ($MissingAsZero) { return '0' }
            return ''
        }
        if ($Value -is [bool]) { if ($Value) { return '1' } else { return '0' } }
        $number = 0L
        if ([int64]::TryParse(([string]$Value).Trim(), [ref]$number)) { return [string]$number }
        return ([string]$Value).Trim()
    }

    if ($null -eq $Value) { return '' }
    $text = ([string]$Value).Trim()
    if ($Name -match '^(?i:h[1-4])$') { return ($text -replace '\s+', '') }
    if ($Name -ieq 'header-protection-key') {
        # Конфиг Amnezia хранит ключ в base64; некоторые RCI-представления могут вернуть hex.
        if ($text -match '^(?i)(?:0x)?[0-9a-f]{64}$') {
            return (($text -replace '(?i)^0x','').ToLowerInvariant())
        }
        try {
            $bytes = [Convert]::FromBase64String($text)
            if ($bytes.Length -eq 32) {
                return ([BitConverter]::ToString($bytes).Replace('-', '').ToLowerInvariant())
            }
        }
        catch { }
    }
    return $text
}

function Test-Awg2AscReadBack {
    param(
        [Parameter(Mandatory)][object]$LiveAsc,
        [Parameter(Mandatory)][System.Collections.IDictionary]$DesiredAsc
    )

    if ($null -eq $LiveAsc) {
        return [pscustomobject]@{ Match = $false; Reason = 'Keenetic не вернул wireguard.asc после записи ASC 2.0.' }
    }

    foreach ($key in $DesiredAsc.Keys) {
        $wanted = Convert-AwgAscCompareValue -Name $key -Value $DesiredAsc[$key] -MissingAsZero
        $liveRaw = Get-NamedPropertyValue -Object $LiveAsc -Name $key
        $live = Convert-AwgAscCompareValue -Name $key -Value $liveRaw -MissingAsZero
        if ($live -cne $wanted) {
            return [pscustomobject]@{
                Match = $false
                Reason = "Проверка значения ASC 2.0 '$key' не пройдена."
            }
        }
    }

    # Проверяем, что при downgrade действительно исчезли активные 3.x-параметры.
    # Часть прошивок может вернуть отсутствующие числовые поля как 0 — это допустимо.
    $awg3Only = @(
        'header-protection-key',
        'content-padding-addition-start','content-padding-addition-end',
        'rekey-after-time-start','rekey-after-time-end',
        'rekey-timeout-start','rekey-timeout-end',
        'reject-after-time-start','reject-after-time-end',
        'keepalive-timeout-start','keepalive-timeout-end',
        'max-handshake-attempts-start','max-handshake-attempts-end',
        'random-trailers','disable-cookies'
    )
    foreach ($key in $awg3Only) {
        $liveRaw = Get-NamedPropertyValue -Object $LiveAsc -Name $key
        $live = Convert-AwgAscCompareValue -Name $key -Value $liveRaw -MissingAsZero
        if ($key -ieq 'header-protection-key') {
            if (-not [string]::IsNullOrWhiteSpace($live)) {
                return [pscustomobject]@{ Match = $false; Reason = 'После downgrade остался HeaderProtectionKey — интерфейс всё ещё в ASC 3.x.' }
            }
        }
        elseif ($live -ne '0') {
            return [pscustomobject]@{ Match = $false; Reason = "После downgrade остался ASC 3.x параметр '$key'=$live." }
        }
    }

    return [pscustomobject]@{ Match = $true; Reason = 'ASC 2.0 записан, параметры 3.x сняты.' }
}

function Test-Awg3AscReadBack {
    param(
        [object]$RouterConfig,
        [object]$LiveAsc,
        [Parameter(Mandatory)][System.Collections.IDictionary]$DesiredAsc
    )

    $liveAsc = $LiveAsc
    if ($null -eq $liveAsc -and $null -ne $RouterConfig) {
        $liveAsc = Get-WireGuardAscFromRouterConfig -RouterConfig $RouterConfig
    }
    if ($null -eq $liveAsc) {
        return [pscustomobject]@{ Match = $false; Reason = 'Keenetic не вернул wireguard.asc после записи ASC 3.x.' }
    }

    foreach ($key in $DesiredAsc.Keys) {
        $wanted = Convert-AwgAscCompareValue -Name $key -Value $DesiredAsc[$key] -MissingAsZero
        $liveRaw = Get-NamedPropertyValue -Object $liveAsc -Name $key
        $live = Convert-AwgAscCompareValue -Name $key -Value $liveRaw -MissingAsZero
        if ($live -cne $wanted) {
            return [pscustomobject]@{
                Match = $false
                Reason = "Проверка значения ASC 3.x '$key' не пройдена."
            }
        }
    }

    return [pscustomobject]@{ Match = $true; Reason = 'ASC 3.x прочитан обратно без расхождений.' }
}

function New-AwgAscCommand {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][System.Collections.IDictionary]$InterfaceMap,
        [Parameter(Mandatory)][bool]$Extended,
        [System.Collections.ArrayList]$Warnings
    )

    $jc = Get-ScalarAwgNumber -Name 'Jc' -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name 'Jc') -Warnings $Warnings
    $jmin = Get-ScalarAwgNumber -Name 'Jmin' -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name 'Jmin') -Warnings $Warnings
    $jmax = Get-ScalarAwgNumber -Name 'Jmax' -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name 'Jmax') -Warnings $Warnings
    $s1 = Get-ScalarAwgNumber -Name 'S1' -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name 'S1') -Warnings $Warnings
    $s2 = Get-ScalarAwgNumber -Name 'S2' -Value (Get-WireGuardConfigValue -Map $InterfaceMap -Name 'S2') -Warnings $Warnings

    $hValues = @()
    foreach ($name in @('H1','H2','H3','H4')) {
        $value = Get-WireGuardConfigValue -Map $InterfaceMap -Name $name
        if ([string]::IsNullOrWhiteSpace($value)) { throw "В AmneziaWG отсутствует параметр $name." }
        if ($Extended) {
            if ($value.Trim() -notmatch '^-?\d+(\s*-\s*-?\d+)?$') { throw "Некорректный ${name}: '$value'." }
            $hValues += ($value.Trim() -replace '\s+', '')
        }
        else { $hValues += Get-LegacyAwgHValue -Name $name -Value $value -Warnings $Warnings }
    }

    $base = "interface $InterfaceName wireguard asc $jc $jmin $jmax $s1 $s2 $($hValues -join ' ')"
    if (-not $Extended) { return $base }

    $s3Raw = Get-WireGuardConfigValue -Map $InterfaceMap -Name 'S3' -Default '0'
    $s4Raw = Get-WireGuardConfigValue -Map $InterfaceMap -Name 'S4' -Default '0'
    if ([string]::IsNullOrWhiteSpace($s3Raw)) { $s3Raw = '0' }
    if ([string]::IsNullOrWhiteSpace($s4Raw)) { $s4Raw = '0' }
    $s3 = Get-ScalarAwgNumber -Name 'S3' -Value $s3Raw -Warnings $Warnings
    $s4 = Get-ScalarAwgNumber -Name 'S4' -Value $s4Raw -Warnings $Warnings

    $iArgs = @()
    foreach ($name in @('I1','I2','I3','I4','I5')) {
        $value = (Get-WireGuardConfigValue -Map $InterfaceMap -Name $name).Trim()
        if ($value -eq '0') { $value = '' }
        $iArgs += Quote-KeeneticCliArgument -Value $value
    }
    return "$base $s3 $s4 $($iArgs -join ' ')"
}

function Set-WireGuardAscFromConfig {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][AllowEmptyCollection()][System.Collections.ArrayList]$Warnings
    )

    if (-not $Config.IsAmnezia) {
        try { Invoke-KeeneticCliCommand -Command "interface $InterfaceName no wireguard asc" -Description 'отключение ASC' | Out-Null }
        catch { [void]$Warnings.Add('Не удалось очистить ASC обычного WireGuard.') }
        return
    }

    if ($Config.IsAmnezia3) {
        # KeeneticOS 5.2 Alpha 11 принимает ASC 3.x только полным набором полей.
        # Пишем структурным RCI, затем обязательно читаем настройки обратно:
        # прошивка может вернуть пустой успешный ответ, но фактически проигнорировать неполный payload.
        $asc3 = New-Awg3AscBody -InterfaceMap $Config.Interface -Warnings $Warnings
        $interfaces = [ordered]@{}
        $interfaces[$InterfaceName] = [ordered]@{
            wireguard = [ordered]@{ asc = $asc3 }
        }
        $payload = [ordered]@{ interface = $interfaces }

        Invoke-KeeneticRciChecked -Method POST -Path 'rci/' -Body $payload -Description 'AmneziaWG 3.x ASC (31 параметр)' | Out-Null

        $asc3Check = $null
        for ($attempt = 1; $attempt -le 3; $attempt++) {
            $liveAsc3 = Get-WireGuardAscLive -InterfaceName $InterfaceName
            $asc3Check = Test-Awg3AscReadBack -LiveAsc $liveAsc3 -DesiredAsc $asc3
            if ($asc3Check.Match) { break }
            if ($attempt -lt 3) { Start-Sleep -Milliseconds 250 }
        }
        if ($null -eq $asc3Check -or -not $asc3Check.Match) {
            $reason = if ($null -eq $asc3Check) { 'нет результата read-back.' } else { $asc3Check.Reason }
            throw "Keenetic не сохранил полный ASC 3.x. $reason"
        }
        Write-Log "WireGuard: $InterfaceName — ASC 3.x записан и проверен чтением обратно (31 поле)."
        return
    }

    if ($Config.IsAmnezia2) {
        # Test9: на KeeneticOS 5.2 Alpha 11 отдельный `no wireguard asc` может
        # отвечать "unable to reset ASC parameters". Для downgrade 3.x -> 2.0
        # используем структурную запись без 3.x ключей. Если текущий ASC 3.x
        # активен, а новый 2.0 имеет S1-S4 < 12, сначала применяем временный
        # bridge с padding >= 12. Это позволяет прошивке снять header protection,
        # после чего сразу записываем реальные значения 2.0.
        $asc2 = New-Awg2AscBody -InterfaceMap $Config.Interface -Warnings $Warnings

        $existingAsc = $null
        try { $existingAsc = Get-WireGuardAscLive -InterfaceName $InterfaceName } catch { }
        $existingHeader = ''
        if ($null -ne $existingAsc) {
            $existingHeader = [string](Get-NamedPropertyValue -Object $existingAsc -Name 'header-protection-key')
        }

        $newAscPayload = {
            param($AscBody, [string]$Description)
            $interfaces = [ordered]@{}
            $interfaces[$InterfaceName] = [ordered]@{
                wireguard = [ordered]@{ asc = $AscBody }
            }
            $payload = [ordered]@{ interface = $interfaces }
            Invoke-KeeneticRciChecked -Method POST -Path 'rci/' -Body $payload -Description $Description | Out-Null

            $check = $null
            for ($attempt = 1; $attempt -le 3; $attempt++) {
                $live = Get-WireGuardAscLive -InterfaceName $InterfaceName
                $check = Test-Awg2AscReadBack -LiveAsc $live -DesiredAsc $AscBody
                if ($check.Match) { break }
                if ($attempt -lt 3) { Start-Sleep -Milliseconds 250 }
            }
            return $check
        }

        $restorePreviousAsc = {
            if ($null -eq $existingAsc) { return }
            try {
                $interfaces = [ordered]@{}
                $interfaces[$InterfaceName] = [ordered]@{
                    wireguard = [ordered]@{ asc = $existingAsc }
                }
                $payload = [ordered]@{ interface = $interfaces }
                Invoke-KeeneticRciChecked -Method POST -Path 'rci/' -Body $payload -Description 'восстановление предыдущего ASC после неудачного downgrade' | Out-Null
                Write-Log "WireGuard: $InterfaceName — предыдущий ASC восстановлен после неудачного downgrade."
            }
            catch {
                Write-Log "WireGuard: НЕ удалось восстановить предыдущий ASC после downgrade: $($_.Exception.Message)"
            }
        }

        $bridgeApplied = $false
        # Test9: не полагаемся на read-back HeaderProtectionKey. На Alpha 11 он может
        # не вернуться в live ASC, хотя текущий туннель фактически использует ASC 3.x.
        # Если целевой AWG 2.0 содержит маленький padding, принудительно делаем bridge
        # при выключенном интерфейсе и затем ПРОВЕРЯЕМ read-back, что 3.x-поля исчезли.
        $needsBridge = $false
        $lowPaddingNames = New-Object System.Collections.ArrayList
        foreach ($name in @('s1','s2','s3','s4')) {
            $v = 0L
            if ([int64]::TryParse([string]$asc2[$name], [ref]$v) -and $v -lt 12) {
                $needsBridge = $true
                [void]$lowPaddingNames.Add(("{0}={1}" -f $name.ToUpperInvariant(),$v))
            }
        }
        if ($needsBridge) {
            $hpkState = if ([string]::IsNullOrWhiteSpace($existingHeader)) { 'не виден в read-back' } else { 'обнаружен' }
            Write-Log ("WireGuard: {0} — Test9 принудительный bridge: target {1}; HeaderProtectionKey {2}." -f `
                $InterfaceName,($lowPaddingNames -join ', '),$hpkState)
        }

        if ($needsBridge) {
            $bridgeAsc = [ordered]@{}
            foreach ($key in $asc2.Keys) { $bridgeAsc[$key] = $asc2[$key] }
            foreach ($name in @('s1','s2','s3','s4')) {
                $v = [int64]$bridgeAsc[$name]
                if ($v -lt 12) { $bridgeAsc[$name] = [int64]12 }
            }

            Write-Log ("WireGuard: {0} — ASC 3.x -> 2.0 bridge: временно S1/S2/S3/S4={1}/{2}/{3}/{4}; интерфейс остаётся down." -f `
                $InterfaceName,$bridgeAsc['s1'],$bridgeAsc['s2'],$bridgeAsc['s3'],$bridgeAsc['s4'])
            try {
                $bridgeCheck = & $newAscPayload $bridgeAsc 'AmneziaWG 2.0 bridge: снять ASC 3.x при безопасном padding'
                if ($null -eq $bridgeCheck -or -not $bridgeCheck.Match) {
                    $reason = if ($null -eq $bridgeCheck) { 'нет результата read-back.' } else { $bridgeCheck.Reason }
                    throw "Bridge принят не полностью. $reason"
                }
                $bridgeApplied = $true
                Write-Log "WireGuard: $InterfaceName — bridge успешен: параметры ASC 3.x сняты, можно применить реальные S3/S4 из AWG 2.0."
            }
            catch {
                throw "Keenetic не принял переходный ASC 2.0 bridge. $($_.Exception.Message)"
            }
        }

        $rciFailure = $null
        try {
            $finalCheck = & $newAscPayload $asc2 'AmneziaWG 2.0 ASC final structured RCI'
            if ($null -eq $finalCheck -or -not $finalCheck.Match) {
                $reason = if ($null -eq $finalCheck) { 'нет результата read-back.' } else { $finalCheck.Reason }
                throw "Keenetic принял RCI, но read-back ASC 2.0 не совпал. $reason"
            }
            Write-Log "WireGuard: $InterfaceName — ASC 2.0 записан через structured RCI и проверен read-back."
            return
        }
        catch {
            $rciFailure = $_.Exception.Message
            Write-Log "WireGuard: финальный RCI ASC 2.0 не сработал, пробуем extended CLI: $rciFailure"
        }

        # После успешного bridge HeaderProtectionKey уже снят, поэтому CLI fallback
        # безопасно применяет реальные S3/S4 (в CLI extended-группа всегда содержит
        # S3/S4 и все I1-I5; отсутствующие I4/I5 передаются как пустые кавычки).
        $cliFailure = $null
        try {
            $extended = New-AwgAscCommand -InterfaceName $InterfaceName -InterfaceMap $Config.Interface -Extended $true -Warnings $Warnings
            Invoke-KeeneticCliCommand -Command $extended -Description 'AmneziaWG 2.0 ASC final extended CLI' | Out-Null

            $asc2Check = $null
            for ($attempt = 1; $attempt -le 3; $attempt++) {
                $liveAsc2 = Get-WireGuardAscLive -InterfaceName $InterfaceName
                $asc2Check = Test-Awg2AscReadBack -LiveAsc $liveAsc2 -DesiredAsc $asc2
                if ($asc2Check.Match) { break }
                if ($attempt -lt 3) { Start-Sleep -Milliseconds 250 }
            }
            if ($null -eq $asc2Check -or -not $asc2Check.Match) {
                $reason = if ($null -eq $asc2Check) { 'нет результата read-back.' } else { $asc2Check.Reason }
                throw "CLI применён, но read-back ASC 2.0 не совпал. $reason"
            }
            Write-Log "WireGuard: $InterfaceName — ASC 2.0 записан через extended CLI и проверен read-back."
            return
        }
        catch {
            $cliFailure = $_.Exception.Message
        }

        if ($bridgeApplied) {
            $s3Final = [string]$asc2['s3']
            $s4Final = [string]$asc2['s4']
            & $restorePreviousAsc
            throw "Bridge подтверждён read-back: ASC 3.x был снят, но Keenetic отверг уже точный AWG 2.0 (S3=$s3Final, S4=$s4Final). RCI: $rciFailure; CLI: $cliFailure"
        }
        throw "Keenetic не принял финальный AWG 2.0; bridge не потребовался. RCI: $rciFailure; CLI: $cliFailure"
    }

    $legacy = New-AwgAscCommand -InterfaceName $InterfaceName -InterfaceMap $Config.Interface -Extended $false -Warnings $Warnings
    try {
        Invoke-KeeneticCliCommand -Command $legacy -Description 'AmneziaWG ASC' | Out-Null
        return
    }
    catch { [void]$Warnings.Add('Legacy ASC не принят; пробуем extended-синтаксис.') }

    $extendedCompat = New-AwgAscCommand -InterfaceName $InterfaceName -InterfaceMap $Config.Interface -Extended $true -Warnings $Warnings
    Invoke-KeeneticCliCommand -Command $extendedCompat -Description 'AmneziaWG ASC extended compatibility' | Out-Null
}

function Set-WireGuardInterfaceAddresses {
    param([string]$InterfaceName,[string]$AddressText,[AllowEmptyCollection()][Collections.ArrayList]$Warnings)
    $addresses=@($AddressText -split ','|ForEach-Object {$_.Trim()}|Where-Object {$_})
    Invoke-KeeneticCliCommand "interface $InterfaceName no ip address" 'clear IPv4' | Out-Null
    Invoke-KeeneticCliCommand "interface $InterfaceName no ipv6 address" 'clear IPv6' | Out-Null
    foreach($address in $addresses){if($address.Contains(':')){$p=Convert-Ipv6CidrToAddressPrefix $address; Invoke-KeeneticCliCommand "interface $InterfaceName ipv6 address $($p.Address)/$($p.Prefix)" 'IPv6 address'|Out-Null}else{$p=Convert-Ipv4CidrToAddressMask $address;Invoke-KeeneticCliCommand "interface $InterfaceName ip address $($p.Address) $($p.Mask)" 'IPv4 address'|Out-Null}}
}

function New-WireGuardPeerShell {
    param([Parameter(Mandatory)][object]$PeerMap)

    $key = Get-WireGuardConfigValue -Map $PeerMap -Name 'PublicKey'
    if ([string]::IsNullOrWhiteSpace($key)) { throw 'В [Peer] отсутствует PublicKey.' }

    $peer = [ordered]@{ key = $key; comment = '' }

    $endpoint = Get-WireGuardConfigValue -Map $PeerMap -Name 'Endpoint'
    if (-not [string]::IsNullOrWhiteSpace($endpoint)) { $peer['endpoint'] = @{ address = $endpoint.Trim() } }

    $psk = Get-WireGuardConfigValue -Map $PeerMap -Name 'PresharedKey'
    if (-not [string]::IsNullOrWhiteSpace($psk)) { $peer['preshared-key'] = $psk.Trim() }

    $keepaliveText = Get-WireGuardConfigValue -Map $PeerMap -Name 'PersistentKeepalive'
    if (-not [string]::IsNullOrWhiteSpace($keepaliveText)) {
        $keepalive = 0
        if (-not [int]::TryParse($keepaliveText.Trim(), [ref]$keepalive) -or $keepalive -lt 0) {
            throw "Некорректный PersistentKeepalive: $keepaliveText"
        }
        if ($keepalive -gt 0) { $peer['keepalive-interval'] = @{ interval = $keepalive } }
    }

    return $peer
}

function Stage-WireGuardPeerWithoutAllowedIps {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][object]$PeerMap
    )

    $newKey = Get-WireGuardConfigValue -Map $PeerMap -Name 'PublicKey'
    $peer = New-WireGuardPeerShell -PeerMap $PeerMap
    $body = [object[]]@([ordered]@{ wireguard = @{ peer = [object[]]@($peer) } })
    Invoke-KeeneticRciChecked -Method POST -Path ("rci/interface/{0}" -f $InterfaceName) -Body $body -Description 'подготовка нового peer через RCI' | Out-Null

    $after = Get-WireGuardInterfaceConfig -InterfaceName $InterfaceName
    if ($null -eq (Find-WireGuardPeerByKey -Config $after -Key $newKey)) {
        throw 'RCI не вернул новый peer после его подготовки. Старый peer ещё не удалён; обновление остановлено.'
    }
}

function Set-WireGuardAllowedIps {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][object]$PeerMap
    )

    $key = Get-WireGuardConfigValue -Map $PeerMap -Name 'PublicKey'
    $quotedKey = Quote-KeeneticCliArgument -Value $key

    try {
        Invoke-KeeneticCliCommand -Command "interface $InterfaceName wireguard peer $quotedKey no allow-ips" -Description 'очистка AllowedIPs нового peer' | Out-Null
    }
    catch {
        # Новый peer может не иметь AllowedIPs; это не ошибка.
    }

    $allowedText = Get-WireGuardConfigValue -Map $PeerMap -Name 'AllowedIPs'
    $allowedItems = @($allowedText -split ',' | ForEach-Object { $_.Trim() } | Where-Object { $_ })
    if ($allowedItems.Count -eq 0) { throw 'В [Peer] отсутствуют AllowedIPs.' }

    foreach ($allowed in $allowedItems) {
        if ($allowed -match ':') {
            $parsed6 = Convert-Ipv6CidrToAddressPrefix -Cidr $allowed
            Invoke-KeeneticCliCommand -Command ("interface {0} wireguard peer {1} allow-ips {2} {3}" -f $InterfaceName,$quotedKey,$parsed6.Address,$parsed6.Prefix) -Description 'IPv6 AllowedIPs' | Out-Null
        }
        else {
            $parsed4 = Convert-Ipv4CidrToAddressMask -Cidr $allowed
            Invoke-KeeneticCliCommand -Command ("interface {0} wireguard peer {1} allow-ips {2} {3}" -f $InterfaceName,$quotedKey,$parsed4.Address,$parsed4.Mask) -Description 'IPv4 AllowedIPs' | Out-Null
        }
    }
}

function Connect-WireGuardPeer {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][string]$Key
    )
    $quotedKey = Quote-KeeneticCliArgument -Value $Key
    Invoke-KeeneticCliCommand -Command "interface $InterfaceName wireguard peer $quotedKey connect" -Description 'активация peer' | Out-Null
}

function Remove-WireGuardPeer {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][string]$Key
    )
    $quotedKey = Quote-KeeneticCliArgument -Value $Key
    Invoke-KeeneticCliCommand -Command "interface $InterfaceName no wireguard peer $quotedKey" -Description 'удаление старого peer' | Out-Null
}

function Get-WireGuardDesiredAllowedTokens {
    param([Parameter(Mandatory)]$PeerMap)
    return @((Get-WireGuardConfigValue $PeerMap AllowedIPs) -split ',' | ForEach-Object {if($_.Trim()){ConvertTo-WireGuardCidr $_.Trim() -Network}} | Sort-Object -Unique)
}

function Get-WireGuardLiveAllowedTokens {
    param([Parameter(Mandatory)]$Peer)
    return @(Get-WireGuardAddressTokens (Get-NamedPropertyValue $Peer allow-ips -NoEnumerate) -Network -Source 'AllowedIPs')
}

function Assert-WireGuardPeerMatchesConfig {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][object]$PeerMap
    )

    $key = Get-WireGuardConfigValue -Map $PeerMap -Name 'PublicKey'
    $live = Get-WireGuardInterfaceConfig -InterfaceName $InterfaceName
    $peer = Find-WireGuardPeerByKey -Config $live -Key $key
    if ($null -eq $peer) { throw 'Новый peer отсутствует после применения.' }

    $wantedEndpoint = (Get-WireGuardConfigValue -Map $PeerMap -Name 'Endpoint').Trim()
    if (-not [string]::IsNullOrWhiteSpace($wantedEndpoint)) {
        $endpointNode = Get-NamedPropertyValue -Object $peer -Name 'endpoint'
        $liveEndpoint = [string](Get-NamedPropertyValue -Object $endpointNode -Name 'address')
        if ($liveEndpoint -ne $wantedEndpoint) { throw "Endpoint не прошёл проверку: '$liveEndpoint' вместо '$wantedEndpoint'." }
    }

    $wantedAllowed = @(Get-WireGuardDesiredAllowedTokens -PeerMap $PeerMap)
    $liveAllowed = @(Get-WireGuardLiveAllowedTokens -Peer $peer)
    if (($wantedAllowed -join '|') -ne ($liveAllowed -join '|')) {
        throw "AllowedIPs не прошли проверку. Нужно: $($wantedAllowed -join ', '); Keenetic: $($liveAllowed -join ', ')."
    }
}

function Test-WireGuardConfigMatchesRouter {
    param([Parameter(Mandatory)][string]$InterfaceName,[Parameter(Mandatory)]$Config)
    try {
        $live=Get-WireGuardInterfaceConfig $InterfaceName
        $expectedPublic=Get-WireGuardPublicKey (Get-WireGuardConfigValue $Config.Interface PrivateKey)
        if((Get-WireGuardLivePublicKey $InterfaceName $live) -cne $expectedPublic){throw 'Публичный ключ интерфейса не соответствует загруженному PrivateKey.'}
        $keys=@(Get-WireGuardPeerKeysFromRouterConfig $live); $wantedKey=Get-WireGuardConfigValue $Config.Peers[0] PublicKey
        if($keys.Count -ne 1 -or $keys[0] -cne $wantedKey){throw 'Набор PublicKey у peer не совпадает.'}
        $peer=Find-WireGuardPeerByKey $live $wantedKey
        $wanted=@((Get-WireGuardConfigValue $Config.Interface Address) -split ','|ForEach-Object {ConvertTo-WireGuardCidr $_.Trim()}|Sort-Object -Unique)
        $ip=Get-NamedPropertyValue $live ip; $ip6=Get-NamedPropertyValue $live ipv6
        $actual=@(@(Get-WireGuardAddressTokens (Get-NamedPropertyValue $ip address -NoEnumerate) -Source 'ip.address') +
            @(Get-WireGuardAddressTokens (Get-NamedPropertyValue $ip6 address -NoEnumerate) -IPv6Interface -Source 'ipv6.address') | Sort-Object -Unique)
        if(($wanted -join '|') -cne ($actual -join '|')){throw 'IPv4/IPv6-адреса интерфейса не совпадают.'}
        $expectedMtu=Get-WireGuardConfigValue $Config.Interface MTU
        if($expectedMtu -ne '' -and [string](Get-NamedPropertyValue $ip mtu) -cne $expectedMtu){throw 'Параметр MTU не совпадает или недоступен для проверки.'}
        $expectedPort=Get-WireGuardConfigValue $Config.Interface ListenPort
        if($expectedPort -ne '') {
            $port=Get-WireGuardConfiguredListenPort $live
            if($null -eq $port){$port=0}
            if($port -ne [int]$expectedPort){throw 'Параметр ListenPort не совпадает или недоступен для проверки.'}
        }
        $endpoint=[string](Get-NamedPropertyValue (Get-NamedPropertyValue $peer endpoint) address)
        if($endpoint -ine (Get-WireGuardConfigValue $Config.Peers[0] Endpoint)){throw 'Endpoint не совпадает.'}
        if((@(Get-WireGuardDesiredAllowedTokens $Config.Peers[0]) -join '|') -cne (@(Get-WireGuardLiveAllowedTokens $peer) -join '|')){throw 'AllowedIPs не совпадают.'}
        $psk=[string](Get-NamedPropertyValue $peer preshared-key); $wantedPsk=Get-WireGuardConfigValue $Config.Peers[0] PresharedKey
        if($psk -ceq [Convert]::ToBase64String((New-Object byte[] 32))){$psk=''}
        if($psk -cne $wantedPsk){throw 'PresharedKey не совпадает или недоступен для проверки.'}
        $ka=[string](Get-NamedPropertyValue (Get-NamedPropertyValue $peer keepalive-interval) interval); if(-not $ka){$ka='0'}
        $wantedKa=Get-WireGuardConfigValue $Config.Peers[0] PersistentKeepalive -Default '0'; if([int]$ka -ne [int]$wantedKa){throw 'PersistentKeepalive не совпадает.'}
        if($Config.IsAmnezia3){$check=Test-Awg3AscReadBack -LiveAsc (Get-WireGuardAscLive $InterfaceName) -DesiredAsc (New-Awg3AscBody -InterfaceMap $Config.Interface); if(-not $check.Match){throw $check.Reason}}
        elseif($Config.IsAmnezia2){$check=Test-Awg2AscReadBack -LiveAsc (Get-WireGuardAscLive $InterfaceName) -DesiredAsc (New-Awg2AscBody -InterfaceMap $Config.Interface); if(-not $check.Match){throw $check.Reason}}
        elseif($Config.IsAmnezia){$check=Test-Awg2AscReadBack -LiveAsc (Get-WireGuardAscLive $InterfaceName) -DesiredAsc (New-Awg2AscBody -InterfaceMap $Config.Interface);if(-not $check.Match){throw $check.Reason}}
        else { $asc=Get-WireGuardAscFromRouterConfig $live; if($null -ne $asc -and ($asc | ConvertTo-Json -Compress -Depth 10) -notin @('{}','null','false')){throw 'Для обычного WireGuard на роутере остались параметры ASC.'} }
        return [pscustomobject]@{Match=$true;Reason='Конфигурация и соответствие PrivateKey проверены.'}
    } catch {return [pscustomobject]@{Match=$false;Reason=$_.Exception.Message}}
}


function Test-KcmPrivateIpv4 {
    param([Parameter(Mandatory)][Net.IPAddress]$Address)
    $b = $Address.GetAddressBytes()
    return $b.Length -eq 4 -and (
        $b[0] -eq 10 -or
        ($b[0] -eq 172 -and $b[1] -ge 16 -and $b[1] -le 31) -or
        ($b[0] -eq 192 -and $b[1] -eq 168)
    )
}

function Get-WireGuardImportTransport {
    # HTTPS uses the existing RCI session. Never downgrade it to an HTTP file transfer.
    $uri = [Uri](Normalize-KeeneticBaseUrl -Value $script:RouterBaseUrl)
    if ($uri.Scheme -eq 'https') { return $null }
    $addresses = @([Net.Dns]::GetHostAddresses($uri.DnsSafeHost))
    if ($uri.Scheme -ne 'http' -or $addresses.Count -ne 1 -or -not (Test-KcmPrivateIpv4 $addresses[0])) {
        throw 'Для HTTP укажите локальный IPv4-адрес роутера. Для удалённого доступа используйте HTTPS.'
    }
    $udp = [Net.Sockets.UdpClient]::new([Net.Sockets.AddressFamily]::InterNetwork)
    try {
        $udp.Connect($addresses[0], $uri.Port)
        $local = $udp.Client.LocalEndPoint.Address
        if (-not (Test-KcmPrivateIpv4 $local)) { throw 'Для обмена .conf по HTTP нужен локальный IPv4-адрес ПК.' }
        return [pscustomobject]@{ LocalIp = $local.ToString(); RouterIp = $addresses[0].ToString() }
    }
    finally { $udp.Dispose() }
}

function Invoke-KeeneticWireGuardNativeImport {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [Parameter(Mandatory)][object]$Config,
        [Parameter(Mandatory)][object]$Transport,
        [Parameter(Mandatory)][hashtable]$UpdateState
    )

    # Serve the validated snapshot from memory exactly once. Do not reopen the
    # user-selected file, write out a plaintext copy, or log the one-time URL.
    $localIp = $Transport.LocalIp
    $token = ([Guid]::NewGuid().ToString('N') + '.conf')
    $job = $null
    try {
        $job = Start-Job -ArgumentList $localIp,$Transport.RouterIp,$Config.RawText,$token -ScriptBlock {
            param($BindIp,$RouterIp,$ConfigText,$Token)
            $listener = $null
            try {
                $ip = [Net.IPAddress]::Parse($BindIp)
                $listener = [Net.Sockets.TcpListener]::new($ip,0)
                $listener.Start()
                $port = ([Net.IPEndPoint]$listener.LocalEndpoint).Port
                Write-Output ("READY:{0}" -f $port)

                $deadline = [DateTime]::UtcNow.AddSeconds(30)
                $served = $false
                while ([DateTime]::UtcNow -lt $deadline -and -not $served) {
                    if (-not $listener.Pending()) {
                        Start-Sleep -Milliseconds 50
                        continue
                    }

                    $client = $listener.AcceptTcpClient()
                    try {
                        if ($client.Client.RemoteEndPoint.Address.ToString() -cne $RouterIp) { continue }
                        $client.ReceiveTimeout = 5000
                        $client.SendTimeout = 5000
                        $stream = $client.GetStream()
                        $reader = New-Object IO.StreamReader($stream,[Text.Encoding]::ASCII,$false,1024,$true)
                        $requestLine = $reader.ReadLine()
                        while ($true) {
                            $line = $reader.ReadLine()
                            if ($null -eq $line -or $line.Length -eq 0) { break }
                        }

                        $wantedPath = '/' + $Token
                        $ok = $false
                        if ($requestLine -match '^GET\s+([^\s]+)\s+HTTP/') {
                            $requestPath = [Uri]::UnescapeDataString([string]$Matches[1])
                            $ok = ($requestPath -ceq $wantedPath)
                        }

                        if ($ok) {
                            $bytes = [Text.Encoding]::UTF8.GetBytes($ConfigText)
                            $header = "HTTP/1.1 200 OK`r`nContent-Type: text/plain; charset=utf-8`r`nContent-Length: $($bytes.Length)`r`nConnection: close`r`nCache-Control: no-store`r`n`r`n"
                            $headBytes = [Text.Encoding]::ASCII.GetBytes($header)
                            $stream.Write($headBytes,0,$headBytes.Length)
                            $stream.Write($bytes,0,$bytes.Length)
                            $stream.Flush()
                            Write-Output ("SERVED:{0}" -f $bytes.Length)
                            $served = $true
                        }
                        else {
                            $body = [Text.Encoding]::ASCII.GetBytes('Not found')
                            $header = "HTTP/1.1 404 Not Found`r`nContent-Length: $($body.Length)`r`nConnection: close`r`n`r`n"
                            $headBytes = [Text.Encoding]::ASCII.GetBytes($header)
                            $stream.Write($headBytes,0,$headBytes.Length)
                            $stream.Write($body,0,$body.Length)
                            $stream.Flush()
                        }
                    }
                    finally { try { $client.Dispose() } catch {} }
                }
                if (-not $served) { Write-Output 'TIMEOUT:NO_REQUEST' }
            }
            catch { Write-Output ("SERVER_ERROR:{0}" -f $_.Exception.Message) }
            finally { if ($null -ne $listener) { try { $listener.Stop() } catch {} } }
        }

        $port = $null
        $readyDeadline = [DateTime]::UtcNow.AddSeconds(8)
        while ([DateTime]::UtcNow -lt $readyDeadline -and $null -eq $port) {
            foreach ($line in @(Receive-Job -Job $job -Keep -ErrorAction SilentlyContinue)) {
                $text = [string]$line
                if ($text -match '^READY:(\d+)$') { $port = [int]$Matches[1]; break }
                if ($text -like 'SERVER_ERROR:*') { throw "Локальный HTTP-сервер не запустился: $text" }
            }
            if ($null -eq $port) {
                if ($job.State -in @('Failed','Stopped','Completed')) { break }
                Start-Sleep -Milliseconds 100
            }
        }
        if ($null -eq $port) {
            $details = (@(Receive-Job -Job $job -Keep -ErrorAction SilentlyContinue) -join '; ')
            throw "Не удалось запустить одноразовую раздачу .conf. $details"
        }

        $url = "http://${localIp}:$port/$token"
        $UpdateState.ParametersMayHaveChanged = $true
        $quotedUrl = Quote-KeeneticCliArgument -Value $url
        Invoke-KeeneticCliCommand -Command "interface $InterfaceName wireguard import $quotedUrl" -Description 'нативный импорт WireGuard .conf через URL' | Out-Null

        $fetchDeadline = [DateTime]::UtcNow.AddSeconds(12)
        $servedOk = $false
        $serverError = ''
        while ([DateTime]::UtcNow -lt $fetchDeadline -and -not $servedOk) {
            foreach ($line in @(Receive-Job -Job $job -Keep -ErrorAction SilentlyContinue)) {
                $text = [string]$line
                if ($text -match '^SERVED:(\d+)$') { $servedOk = $true; break }
                if ($text -like 'SERVER_ERROR:*') { $serverError = $text }
            }
            if (-not $servedOk) {
                if ($job.State -in @('Failed','Stopped','Completed')) { break }
                Start-Sleep -Milliseconds 100
            }
        }
        if (-not $servedOk) {
            $details = (@(Receive-Job -Job $job -Keep -ErrorAction SilentlyContinue) -join '; ')
            if (-not [string]::IsNullOrWhiteSpace($serverError)) { $details = "$serverError; $details" }
            throw "Keenetic не забрал .conf с ПК по LAN. Проверьте, не блокирует ли Windows Firewall локальный HTTP-сервер Keenetic Config Manager/Windows PowerShell. $details"
        }

        Write-Log "WireGuard: native import $InterfaceName — Keenetic скачал .conf ($($Config.FileName))."
    }
    finally {
        if ($null -ne $job) {
            try { Stop-Job -Job $job -ErrorAction SilentlyContinue | Out-Null } catch {}
            try { Remove-Job -Job $job -Force -ErrorAction SilentlyContinue | Out-Null } catch {}
        }
    }
}

function Apply-WireGuardConfigCore {
    param([Parameter(Mandatory)][string]$InterfaceName,[Parameter(Mandatory)]$Config,[Parameter(Mandatory)][AllowEmptyCollection()][Collections.ArrayList]$Warnings,[hashtable]$UpdateState=@{},$Transport,[string]$StagedKey)
    if($InterfaceName -notmatch '^Wireguard\d+$'){throw 'Некорректное имя интерфейса WireGuard.'}
    $target=Get-WireGuardImmutableConfig $Config
    $before=Get-WireGuardInterfaceConfig $InterfaceName
    Get-WireGuardLivePublicKey $InterfaceName $before | Out-Null
    $oldKeys=@(Get-WireGuardPeerKeysFromRouterConfig $before)
    # A failed staged replacement can leave exactly the old and the new peer.
    # A verified rollback may clean up that pair, never an unrelated peer.
    $newKey=Get-WireGuardConfigValue $target.Peers[0] PublicKey
    $knownPair=$StagedKey -and $StagedKey -cne $newKey -and $oldKeys.Count -eq 2 -and
        $oldKeys -ccontains $newKey -and $oldKeys -ccontains $StagedKey
    if($oldKeys.Count -gt 1 -and -not $knownPair){throw 'Обновление интерфейса с несколькими peer не поддерживается. Peer не изменены.'}
    $UpdateState.Stage='выключение интерфейса'
    $UpdateState.DisableAttempted=$true
    Invoke-KeeneticRciChecked -Method POST -Path "rci/interface/$InterfaceName" -Body @{down=$true} -Description 'выключение интерфейса перед обновлением'|Out-Null
    $UpdateState.Stage='проверка выключения интерфейса'
    Assert-WireGuardAdministrativeState -InterfaceName $InterfaceName -ExpectedUp $false
    # No finally-up: uncertain or partially applied settings must remain inactive.
    $native = $false
    if ($null -ne $Transport) {
        $UpdateState.Stage = 'импорт .conf'
        try {
            Invoke-KeeneticWireGuardNativeImport -InterfaceName $InterfaceName -Config $target -Transport $Transport -UpdateState $UpdateState
            $native = $true
            Start-Sleep -Milliseconds 350
        }
        catch {
            # Retry field by field only when the firmware does not implement
            # this command. Never retry after an ambiguous transfer or read-back.
            if ($_.Exception.Message -notmatch '(?i)(unknown command|invalid command|no such command|unexpected token.*import)') { throw }
            [void]$Warnings.Add('KeeneticOS не поддерживает импорт по URL. Параметры переданы через RCI.')
        }
    }
    if (-not $native) {
        $UpdateState.Stage='запись параметров WireGuard'
        $UpdateState.ParametersMayHaveChanged=$true
        if(-not $target.IsAmnezia -or (-not $target.IsAmnezia2 -and -not $target.IsAmnezia3)){Invoke-KeeneticCliCommand "interface $InterfaceName no wireguard asc" 'clear ASC'|Out-Null}
        if($target.IsAmnezia){Set-WireGuardAscFromConfig $InterfaceName $target $Warnings}
        Stage-WireGuardPeerWithoutAllowedIps $InterfaceName $target.Peers[0]
        $quoted=Quote-KeeneticCliArgument $newKey
        if(-not (Get-WireGuardConfigValue $target.Peers[0] PresharedKey)){Invoke-KeeneticCliCommand "interface $InterfaceName wireguard peer $quoted no preshared-key" 'clear PresharedKey'|Out-Null}
        if(-not (Get-WireGuardConfigValue $target.Peers[0] Endpoint)){Invoke-KeeneticCliCommand "interface $InterfaceName wireguard peer $quoted no endpoint" 'clear endpoint'|Out-Null}
        $ka=Get-WireGuardConfigValue $target.Peers[0] PersistentKeepalive -Default '0'; if([int]$ka -eq 0){Invoke-KeeneticCliCommand "interface $InterfaceName wireguard peer $quoted no keepalive-interval" 'clear keepalive'|Out-Null}
        Set-WireGuardInterfaceAddresses $InterfaceName (Get-WireGuardConfigValue $target.Interface Address) $Warnings
        Invoke-KeeneticCliCommand "interface $InterfaceName ip mtu $($target.Interface.MTU)" 'MTU'|Out-Null
        $port=Get-WireGuardConfigValue $target.Interface ListenPort
        if($port -ne ''){
            if([int]$port -eq 0){Invoke-KeeneticCliCommand "interface $InterfaceName no wireguard listen-port" 'auto listen port'|Out-Null}
            else{Invoke-KeeneticCliCommand "interface $InterfaceName wireguard listen-port $port" 'listen port'|Out-Null}
        }
        Invoke-KeeneticCliCommand "interface $InterfaceName wireguard private-key $(Quote-KeeneticCliArgument (Get-WireGuardConfigValue $target.Interface PrivateKey))" 'private key'|Out-Null
        Set-WireGuardAllowedIps $InterfaceName $target.Peers[0]
        Connect-WireGuardPeer $InterfaceName $newKey
        Assert-WireGuardPeerMatchesConfig $InterfaceName $target.Peers[0]
        foreach($oldKey in $oldKeys){if($oldKey -cne $newKey){Remove-WireGuardPeer $InterfaceName $oldKey}}
    }
    Assert-WireGuardAdministrativeState -InterfaceName $InterfaceName -ExpectedUp $false
    $UpdateState.Stage='проверка записанных параметров'
    $check=Test-WireGuardConfigMatchesRouter $InterfaceName $target
    if(-not $check.Match){throw "Проверка WireGuard после записи не пройдена: $($check.Reason). Интерфейс остаётся выключенным."}

}

function Restore-WireGuardFromBaseline {
    param([Parameter(Mandatory)][string]$InterfaceName,[Parameter(Mandatory)]$BaselineConfig,$RouterConfigBefore,[Parameter(Mandatory)][AllowEmptyCollection()][string[]]$RoutesBefore,[Nullable[bool]]$OriginalEnabled=$null,$Transport,[string]$StagedKey)
    $warnings=New-Object Collections.ArrayList
    $target=Complete-WireGuardSnapshot -Config $BaselineConfig -RouterConfig $RouterConfigBefore
    Apply-WireGuardConfigCore $InterfaceName $target $warnings -Transport $Transport -StagedKey $StagedKey
    $check=Test-WireGuardConfigMatchesRouter $InterfaceName $target
    if(-not $check.Match){throw "Проверка конфигурации после отката не пройдена: $($check.Reason)"}
    $running=Invoke-KeeneticTextGet 'ci/running-config.txt'
    if([string]::IsNullOrWhiteSpace($running) -or $running.Length -lt 200){throw 'Маршруты после отката не проверены: получен неполный running-config. Сохранение не выполнялось.'}
    if(($RoutesBefore -join "`n") -cne ((@(Get-WireGuardAllRouteLines $running)) -join "`n")){throw 'Откат не завершён: исходные маршруты не восстановлены. Конфигурация не сохранена; туннель остаётся выключенным.'}
    # A live fallback here would observe the temporary disabled state. Keep the
    # enablement captured before the update, including for flagless snapshots.
    $expectedUp=if($null -ne $OriginalEnabled){[bool]$OriginalEnabled}else{Test-WireGuardConfiguredUp $RouterConfigBefore}
    if($expectedUp){Invoke-KeeneticRciChecked -Method POST -Path "rci/interface/$InterfaceName" -Body @{up=$true} -Description 'включение проверенной конфигурации отката'|Out-Null}
    Assert-WireGuardAdministrativeState -InterfaceName $InterfaceName -ExpectedUp $expectedUp
    Invoke-KeeneticCliCommand 'system configuration save' 'сохранение проверенного отката' | Out-Null
    return @($warnings)
}

function Apply-WireGuardConfigSafely {
    param([Parameter(Mandatory)][string]$InterfaceName,[Parameter(Mandatory)]$Config,[ValidateSet('update','rollback')][string]$Operation='update')
    if($InterfaceName -notmatch '^Wireguard\d+$'){throw 'Некорректное имя интерфейса WireGuard.'}
    $immutable=Get-WireGuardImmutableConfig $Config
    $transport=Get-WireGuardImportTransport
    # Load and check the local verifier before disabling or writing anything.
    Get-WireGuardPublicKey (Get-WireGuardConfigValue $immutable.Interface PrivateKey) | Out-Null
    $before=Get-WireGuardInterfaceConfig $InterfaceName
    $wasUp=Test-WireGuardConfiguredUp -RouterConfig $before -InterfaceName $InterfaceName
    Get-WireGuardLivePublicKey $InterfaceName $before|Out-Null
    $target=Complete-WireGuardSnapshot $immutable $before
    $baseline=$null
    try {$candidate=Get-WireGuardBaselineConfig $InterfaceName;if($null -ne $candidate -and (Test-WireGuardConfigMatchesRouter $InterfaceName $candidate).Match){$baseline=Complete-WireGuardSnapshot $candidate $before}}catch{Write-Log 'WireGuard: снимок для отката недоступен; автоматический откат невозможен.'}
    # A port change requires the previous value for a verified automatic rollback.
    $writesListenPort=(Get-WireGuardConfigValue $target.Interface ListenPort) -ne ''
    if($null -ne $baseline -and $writesListenPort -and (Get-WireGuardConfigValue $baseline.Interface ListenPort) -eq ''){$baseline=$null}
    if($Operation -eq 'rollback' -and $null -eq $baseline){throw 'Для текущего состояния нет проверенного снимка отката. Сначала сохраните подтверждённую рабочую конфигурацию.'}
    $backup=Save-WireGuardSafetyBackup $InterfaceName $before $baseline $Operation
    $warnings=New-Object Collections.ArrayList
    $updateState=@{Stage='подготовка интерфейса';DisableAttempted=$false;ParametersMayHaveChanged=$false}
    try {
        Apply-WireGuardConfigCore $InterfaceName $target $warnings -Transport $transport -UpdateState $updateState
        $updateState.Stage='проверка маршрутов'
        $running=Invoke-KeeneticTextGet 'ci/running-config.txt'
        if([string]::IsNullOrWhiteSpace($running) -or $running.Length -lt 200){throw 'После обновления получен неполный running-config.'}
        Write-KcmProtectedText -Path (Join-Path $backup.Folder 'running-config-after.txt') -Text $running
        $routes=@(Get-WireGuardRouteLines $running $InterfaceName)
        [IO.File]::WriteAllLines((Join-Path $backup.Folder "$InterfaceName-routes-after.txt"),[string[]]$routes,[Text.Encoding]::UTF8)
        if(($backup.AllRoutesBefore -join "`n") -cne ((@(Get-WireGuardAllRouteLines $running)) -join "`n")){throw 'Маршруты изменились. Сохранение и включение этой конфигурации запрещены.'}
        $updateState.Stage='итоговая проверка параметров'
        $check=Test-WireGuardConfigMatchesRouter $InterfaceName $target
        if(-not $check.Match){throw "Итоговая проверка не пройдена: $($check.Reason)"}
        $updateState.Stage='восстановление исходного включения интерфейса'
        if($wasUp){Invoke-KeeneticRciChecked -Method POST -Path "rci/interface/$InterfaceName" -Body @{up=$true} -Description 'включение проверенного интерфейса'|Out-Null}
        $updateState.Stage='проверка исходного включения интерфейса'
        Assert-WireGuardAdministrativeState -InterfaceName $InterfaceName -ExpectedUp $wasUp
        $updateState.Stage='сохранение конфигурации'
        Invoke-KeeneticCliCommand 'system configuration save' 'сохранение проверенной конфигурации'|Out-Null
        try{Save-WireGuardBaselineConfig $InterfaceName $target|Out-Null}catch{[void]$warnings.Add('Обновление завершено, но зашифрованный снимок для следующего отката сохранить не удалось.')}
        Mark-WireGuardSafetyBackupSuccess $backup.Folder $Operation
        return [pscustomobject]@{BackupFolder=$backup.Folder;Warnings=@($warnings);RouteCount=$routes.Count;Operation=$Operation;WasEnabled=$wasUp;AutoRollbackAvailable=($null -ne $baseline)}
    } catch {
        $failure=$_.Exception.Message -replace '(?i)http://[^/\s]+/[0-9a-f]{32}\.conf','[одноразовая ссылка]'
        $failure=$failure -replace '(?<![A-Za-z0-9+/])[A-Za-z0-9+/]{43}=', '[ключ]'
        $failedStage=[string]$updateState.Stage
        Write-Log "WireGuard ${InterfaceName}: ошибка на этапе «$failedStage»."
        if(-not $updateState.ParametersMayHaveChanged) {
            try {
                if($updateState.DisableAttempted) {
                    $restoreState=if($wasUp){@{up=$true}}else{@{down=$true}}
                    Invoke-KeeneticRciChecked -Method POST -Path "rci/interface/$InterfaceName" -Body $restoreState -Description 'восстановление включения после ошибки подготовки'|Out-Null
                }
                Assert-WireGuardAdministrativeState -InterfaceName $InterfaceName -ExpectedUp $wasUp
            } catch {
                throw "Ошибка подготовки на этапе «$failedStage»: $failure. Исходное включение интерфейса подтвердить не удалось: $($_.Exception.Message). Резервная копия: $($backup.Folder)"
            }
            throw "Обновление отменено на этапе «$failedStage»: $failure. Исходное включение интерфейса подтверждено. Резервная копия: $($backup.Folder)"
        }
        try {
            Invoke-KeeneticRciChecked -Method POST -Path "rci/interface/$InterfaceName" -Body @{down=$true} -Description 'выключение интерфейса после ошибки'|Out-Null
            Assert-WireGuardAdministrativeState -InterfaceName $InterfaceName -ExpectedUp $false
        } catch {Write-Log 'WireGuard: после ошибки не удалось подтвердить выключение интерфейса.'}
        if($null -ne $baseline) {
            try {Restore-WireGuardFromBaseline -InterfaceName $InterfaceName -BaselineConfig $baseline -RouterConfigBefore $before -RoutesBefore $backup.AllRoutesBefore -OriginalEnabled $wasUp -Transport $transport -StagedKey $target.Peers[0].PublicKey|Out-Null}
            catch {throw "Ошибка обновления на этапе «$failedStage»: $failure. Автоматический откат не завершён: $($_.Exception.Message). Проверьте состояние роутера. Резервная копия: $($backup.Folder)"}
            throw "Обновление отменено на этапе «$failedStage»: $failure. Исходная конфигурация и маршруты проверены перед сохранением отката. Резервная копия: $($backup.Folder)"
        }
        throw "Ошибка обновления на этапе «$failedStage»: $failure. Автоматический откат недоступен; отправлена команда выключения туннеля. При потере ответа конфигурация могла измениться или сохраниться. Резервная копия: $($backup.Folder)"
    }
}

function Get-WireGuardConfigTypeText {
    param([object]$Config)
    if ($null -eq $Config) { return '—' }
    if ($Config.IsAmnezia3) { return 'AmneziaWG 3.0/3.1 / ASC 3.x' }
    if ($Config.IsAmnezia2) { return 'AmneziaWG 2.0 / structured ASC' }
    if ($Config.IsAmnezia) { return 'AmneziaWG / ASC' }
    return 'WireGuard'
}

function Get-WireGuardPreviewText {
    param([Parameter(Mandatory)][object]$Config)

    $peer = $Config.Peers[0]
    $address = Get-WireGuardConfigValue -Map $Config.Interface -Name 'Address' -Default '—'
    $endpoint = Get-WireGuardConfigValue -Map $peer -Name 'Endpoint' -Default '—'
    $allowed = Get-WireGuardConfigValue -Map $peer -Name 'AllowedIPs' -Default '—'
    $dns = Get-WireGuardConfigValue -Map $Config.Interface -Name 'DNS' -Default '—'
    $mtu = Get-WireGuardConfigValue -Map $Config.Interface -Name 'MTU' -Default 'не задан — оставим текущий'

    $asc = 'нет'
    if ($Config.IsAmnezia) {
        $ascParts = @()
        foreach ($name in @(
            'Jc','Jmin','Jmax','S1','S2','S3','S4','H1','H2','H3','H4','I1','I2','I3','I4','I5',
            'HeaderProtectionKey','ContentPaddingAddition','RekeyAfterTime','RekeyTimeout',
            'RejectAfterTime','KeepaliveTimeout','MaxHandshakeAttempts','RandomTrailers','DisableCookies'
        )) {
            $value = Get-WireGuardConfigValue -Map $Config.Interface -Name $name
            if (-not [string]::IsNullOrWhiteSpace($value)) {
                if ($name -eq 'HeaderProtectionKey') { $value = 'скрыт' }
                $ascParts += "$name=$value"
            }
        }
        $asc = $ascParts -join '; '
    }

    return @(
        "Файл: $($Config.FileName)",
        "Тип: $(Get-WireGuardConfigTypeText -Config $Config)",
        "Address: $address",
        "MTU: $mtu",
        "Endpoint: $endpoint",
        "AllowedIPs: $allowed",
        'PrivateKey / PublicKey: найдены ✓',
        "ASC: $asc",
        "DNS из файла: $dns (НЕ применяем)",
        'Перед обновлением: проверка .conf + safety-backup startup/running/routes',
        'Проверим параметры подключения и маршруты перед сохранением'
    ) -join "`r`n"
}

function Test-WireGuardBaselineExists {
    param([Parameter(Mandatory)][string]$InterfaceName)
    $path = Get-WireGuardBaselinePath -InterfaceName $InterfaceName
    return (Test-Path -LiteralPath $path -PathType Leaf) -and (Test-WireGuardBaselineRouterMatch -InterfaceName $InterfaceName)
}

function Update-WireGuardUiState {
    if ($null -eq $wireGuardApplyButton) { return }
    $interfaceName = [string]$wireGuardInterfaceCombo.SelectedItem
    $hasConfig = $null -ne $script:LoadedWireGuardConfig
    $hasInterface = -not [string]::IsNullOrWhiteSpace($interfaceName)

    $wireGuardApplyButton.Enabled = $hasConfig -and $hasInterface
    if ($null -ne $wireGuardBaselineButton) { $wireGuardBaselineButton.Enabled = $false }
    if ($null -ne $wireGuardRollbackButton) { $wireGuardRollbackButton.Enabled = $false }
    if ($null -ne $wireGuardBaselineStateLabel) {
        $wireGuardBaselineStateLabel.Text = 'Резервная копия создаётся автоматически'
        $wireGuardBaselineStateLabel.ForeColor = $KcmGreen
    }
}

function Set-KcmWireGuardList {
    param([string[]]$Names, [string]$PreferredInterface = '')
    $wireGuardInterfaceCombo.Items.Clear()
    foreach ($name in $Names) { [void]$wireGuardInterfaceCombo.Items.Add($name) }
    if ($wireGuardInterfaceCombo.Items.Count -gt 0) {
        $wireGuardInterfaceCombo.SelectedIndex = [Math]::Max(0, $wireGuardInterfaceCombo.Items.IndexOf($PreferredInterface))
    }
    Update-WireGuardUiState
}

function Initialize-WireGuardInterfacesQuiet {
    # The cache contains only the router origin and canonical interface IDs.
    # No automatic login, including on a first run with an empty cache.
    if (-not (Test-Path -LiteralPath $CredentialPath)) { return }
    $wireGuardStatusLabel.Text = 'Нажмите «Обновить список» для поиска интерфейсов на Keenetic.'
    if (-not (Test-Path -LiteralPath $WireGuardInterfaceCachePath)) { return }
    try {
        $cache = [IO.File]::ReadAllText($WireGuardInterfaceCachePath) | ConvertFrom-Json
        if ($cache.Router -ne $script:RouterBaseUrl) { return }
        $names = @($WireGuardInterfaceCandidates | Where-Object { $_ -in $cache.Names })
        if ($names.Count -gt 0) {
            Set-KcmWireGuardList -Names $names
            $wireGuardStatusLabel.Text = 'Список из кэша. Нажмите «Обновить список» для проверки состояния на Keenetic.'
        }
    }
    catch { Write-Log 'Не удалось прочитать кэш интерфейсов WireGuard.' }
}

function Refresh-WireGuardInterfaces {
    $previous = [string]$wireGuardInterfaceCombo.SelectedItem
    $wireGuardStatusLabel.Text = 'Обновляем список WireGuard…'
    try {
        $names = @(Get-WireGuardInterfaceNames -PreferredInterface $previous)
        Set-KcmWireGuardList -Names $names -PreferredInterface $previous
        try {
            $json = @{ Router = $script:RouterBaseUrl; Names = $names } | ConvertTo-Json -Compress
            [IO.File]::WriteAllText($WireGuardInterfaceCachePath, $json, [Text.UTF8Encoding]::new($false))
        }
        catch { Write-Log 'Не удалось сохранить кэш интерфейсов WireGuard.' }
        if ($names.Count -eq 0) {
            $wireGuardStatusLabel.Text = 'WireGuard-интерфейсы не найдены.'
            return
        }
        if (-not $autoPollCheck.IsChecked) { Update-WireGuardRuntimeStatusLabel }
    }
    catch {
        Close-KeeneticSession
        $wireGuardStatusLabel.Text = "Ошибка чтения Keenetic: $($_.Exception.Message)"
        $wireGuardStatusLabel.ForeColor = $KcmMuted
    }
}

function Load-WireGuardConfigPath {
    param(
        [Parameter(Mandatory)][string]$Path,
        [switch]$RequireConfExtension
    )

    try {
        if ([string]::IsNullOrWhiteSpace($Path)) { throw 'Путь к конфигу пуст.' }
        $resolvedPath = [System.IO.Path]::GetFullPath($Path)
        if (-not (Test-Path -LiteralPath $resolvedPath -PathType Leaf)) { throw "Файл не найден: $resolvedPath" }
        if ($RequireConfExtension -and -not [string]::Equals([System.IO.Path]::GetExtension($resolvedPath),'.conf',[System.StringComparison]::OrdinalIgnoreCase)) {
            throw 'Для Drag & Drop перетащите файл с расширением .conf.'
        }

        $config = Read-WireGuardConfigFile -Path $resolvedPath
        $script:LoadedWireGuardConfig = $config
        $script:LoadedWireGuardConfigPath = $resolvedPath
        $wireGuardConfigPathBox.Text = $resolvedPath
        $wireGuardPreviewBox.Text = Get-WireGuardPreviewText -Config $config
        $wireGuardStatusLabel.Text = "Конфиг загружен: $(Get-WireGuardConfigTypeText -Config $config)."
        $wireGuardStatusLabel.ForeColor = $KcmMuted
        Update-WireGuardUiState
        return $true
    }
    catch {
        $script:LoadedWireGuardConfig = $null
        $script:LoadedWireGuardConfigPath = $null
        Update-WireGuardUiState
        $wireGuardStatusLabel.Text = "Ошибка конфига: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show("Не удалось открыть конфиг:`r`n$($_.Exception.Message)",$AppName,[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
        return $false
    }
}

function Select-WireGuardConfigFile {
    $dialog = [System.Windows.Forms.OpenFileDialog]::new()
    $dialog.Title = 'Выберите WireGuard / AmneziaWG конфиг'
    $dialog.Filter = 'WireGuard / AmneziaWG (*.conf)|*.conf|Все файлы (*.*)|*.*'
    $dialog.CheckFileExists = $true
    $dialog.Multiselect = $false
    try {
        if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
        [void](Load-WireGuardConfigPath -Path $dialog.FileName)
    }
    finally { $dialog.Dispose() }
}

function Handle-WireGuardDragEnter {
    param($Sender, $EventArgs)
    try {
        if ($EventArgs.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) {
            $files = @($EventArgs.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop))
            if ($files.Count -gt 0 -and [string]::Equals([System.IO.Path]::GetExtension([string]$files[0]),'.conf',[System.StringComparison]::OrdinalIgnoreCase)) {
                $EventArgs.Effect = [System.Windows.Forms.DragDropEffects]::Copy
                return
            }
        }
    }
    catch {}
    $EventArgs.Effect = [System.Windows.Forms.DragDropEffects]::None
}

function Handle-WireGuardDragDrop {
    param($Sender, $EventArgs)
    try {
        if (-not $EventArgs.Data.GetDataPresent([System.Windows.Forms.DataFormats]::FileDrop)) { return }
        $files = @($EventArgs.Data.GetData([System.Windows.Forms.DataFormats]::FileDrop))
        if ($files.Count -eq 0) { return }
        if ($files.Count -gt 1) {
            [System.Windows.Forms.MessageBox]::Show('Перетащите один .conf за раз.',$AppName,[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
            return
        }
        [void](Load-WireGuardConfigPath -Path ([string]$files[0]) -RequireConfExtension)
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Не удалось обработать файл:`r`n$($_.Exception.Message)",$AppName,[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
}

function Save-LoadedWireGuardAsBaseline {
    if ($null -eq $script:LoadedWireGuardConfig) {
        [System.Windows.Forms.MessageBox]::Show('Сначала загрузите ТЕКУЩИЙ рабочий .conf.',$AppName) | Out-Null
        return
    }
    $interfaceName = [string]$wireGuardInterfaceCombo.SelectedItem
    if ([string]::IsNullOrWhiteSpace($interfaceName)) { return }

    try {
        $match = Test-WireGuardConfigMatchesRouter -InterfaceName $interfaceName -Config $script:LoadedWireGuardConfig
        if (-not $match.Match) {
            throw "Этот .conf НЕ похож на текущую конфигурацию ${interfaceName}: $($match.Reason)"
        }
        Save-WireGuardBaselineConfig -InterfaceName $interfaceName -Config $script:LoadedWireGuardConfig | Out-Null
        Update-WireGuardUiState
        $wireGuardStatusLabel.Text = "Rollback-база $interfaceName сохранена через Windows DPAPI."
        [System.Windows.Forms.MessageBox]::Show(
            "Готово. Этот .conf сохранён как текущая rollback-база для $interfaceName.`r`n`r`nPrivateKey хранится локально в зашифрованном виде Windows DPAPI.",
            'WireGuard / AmneziaWG',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Rollback-база НЕ сохранена:`r`n$($_.Exception.Message)",'WireGuard / AmneziaWG',[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
}

function Restore-KeeneticStartupConfigFile {
    param([Parameter(Mandatory)][string]$Path)
    $text=Read-KcmProtectedText -Path $Path
    $bytes=[Text.UTF8Encoding]::new($false).GetBytes($text)
    if($bytes.Length -lt 200 -or ($text -notmatch '(?m)^\s*interface\s+' -and $text -notmatch '(?m)^\s*system\s+')){throw 'Резервная копия не содержит корректную полную стартовую конфигурацию.'}
    $putResult=Invoke-KeeneticRciChecked -Method POST -Path 'rci/' -Body @{put=@{filename='flash:startup-config';size=$bytes.Length}} -Description 'подготовка восстановления стартовой конфигурации'
    $port=[string](Get-NamedPropertyValue (Get-NamedPropertyValue (Get-NamedPropertyValue $putResult put) port) port)
    if(-not $port){throw 'Роутер не вернул порт для загрузки конфигурации.'}
    $session=Get-KeeneticSession
    $multipart=[Net.Http.MultipartFormDataContent]::new();$fileContent=[Net.Http.ByteArrayContent]::new($bytes)
    $fileContent.Headers.ContentType=[Net.Http.Headers.MediaTypeHeaderValue]::Parse('text/plain')
    $multipart.Add($fileContent,'Filedata','startup-config.txt')
    $request=[Net.Http.HttpRequestMessage]::new([Net.Http.HttpMethod]::Post,'fui/');$request.Headers.Add('port',$port);$request.Content=$multipart
    try {
        $response=$session.Client.SendAsync($request).GetAwaiter().GetResult()
        try {
            $body=$response.Content.ReadAsStringAsync().GetAwaiter().GetResult()
            if(-not $response.IsSuccessStatusCode){throw "Загрузка стартовой конфигурации не удалась: HTTP $([int]$response.StatusCode)."}
            if($body.TrimStart().StartsWith('{') -or $body.TrimStart().StartsWith('[')){Assert-KeeneticRciResult -Result ($body|ConvertFrom-Json) -Description 'загрузка стартовой конфигурации'}
        } finally {$response.Dispose()}
    } finally {$request.Dispose();$multipart.Dispose();[Array]::Clear($bytes,0,$bytes.Length)}
    Invoke-KeeneticRciChecked -Method POST -Path 'rci/' -Body @{system=@{reboot=@{}}} -Description 'перезагрузка после восстановления'|Out-Null
}

function Select-AndRestoreStartupBackup {
    $dialog = [System.Windows.Forms.OpenFileDialog]::new()
    $dialog.Title = 'Выберите startup-config.txt из safety-backup'
    $dialog.Filter = 'Keenetic startup-config (startup-config.txt)|startup-config.txt|Text (*.txt)|*.txt'
    $dialog.CheckFileExists = $true
    try {
        if ($dialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK) { return }
        $answer = [System.Windows.Forms.MessageBox]::Show(
            "Восстановить ВЕСЬ startup-config из:`r`n$($dialog.FileName)`r`n`r`nРоутер будет перезагружен. Это откатит маршруты и остальные настройки из файла. PrivateKey WireGuard в startup-config не хранится — для него используется отдельная rollback-база.",
            'Восстановление Keenetic',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }
        Restore-KeeneticStartupConfigFile -Path $dialog.FileName
        [System.Windows.Forms.MessageBox]::Show('startup-config загружен. Keenetic перезагружается.',$AppName,[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Information) | Out-Null
    }
    catch {
        [System.Windows.Forms.MessageBox]::Show("Не удалось восстановить startup-config:`r`n$($_.Exception.Message)",$AppName,[System.Windows.Forms.MessageBoxButtons]::OK,[System.Windows.Forms.MessageBoxIcon]::Error) | Out-Null
    }
    finally { $dialog.Dispose() }
}


function Start-WireGuardLastUpdateRollback {
    $interfaceName = [string]$wireGuardInterfaceCombo.SelectedItem
    if ([string]::IsNullOrWhiteSpace($interfaceName)) {
        [System.Windows.Forms.MessageBox]::Show('Выберите WireGuard-интерфейс.',$AppName) | Out-Null
        return
    }

    $backupInfo = Get-LatestWireGuardSuccessfulUpdateBackup -InterfaceName $interfaceName
    if ($null -eq $backupInfo) {
        [System.Windows.Forms.MessageBox]::Show(
            'Нет последнего успешного обновления, доступного для быстрого отката.',
            'WireGuard / AmneziaWG',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
        Update-WireGuardUiState
        return
    }

    try {
        $targetConfig = Read-WireGuardDpapiConfig -Path $backupInfo.RollbackPath -InterfaceName $interfaceName
        $targetPeer = $targetConfig.Peers[0]
        $targetEndpoint = Get-WireGuardConfigValue -Map $targetPeer -Name 'Endpoint' -Default '—'
        $answer = [System.Windows.Forms.MessageBox]::Show(
            "Откатить ПОСЛЕДНЕЕ успешное обновление $interfaceName?`r`n`r`nВернём конфиг, который был до обновления.`r`nEndpoint: $targetEndpoint`r`nSafety-backup: $($backupInfo.Folder)`r`n`r`nПеред откатом программа ещё раз сохранит ТЕКУЩЕЕ состояние и проверит маршруты.",
            'Откат последнего WireGuard-обновления',
            [System.Windows.Forms.MessageBoxButtons]::YesNo,
            [System.Windows.Forms.MessageBoxIcon]::Warning
        )
        if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }

        $wireGuardApplyButton.Enabled = $false
        $wireGuardRollbackButton.Enabled = $false
        $wireGuardRefreshButton.Enabled = $false
        $wireGuardBrowseButton.Enabled = $false
        $wireGuardBaselineButton.Enabled = $false
        $wireGuardStatusLabel.ForeColor = $KcmMuted
        $wireGuardStatusLabel.Text = "Safety backup + откат $interfaceName…"
        [System.Windows.Forms.Application]::DoEvents()

        $result = Apply-WireGuardConfigSafely -InterfaceName $interfaceName -Config $targetConfig -Operation 'rollback'
        Mark-WireGuardUpdateBackupRolledBack -Folder $backupInfo.Folder

        $key = Get-WireGuardConfigValue -Map $targetPeer -Name 'PublicKey'
        $runtime = $null
        try { $runtime = Wait-WireGuardRuntimeStatus -InterfaceName $interfaceName -PublicKey $key }
        catch { Write-Log "WireGuard: статус после rollback недоступен: $($_.Exception.Message)" }

        if ($null -ne $runtime) {
            $wireGuardStatusLabel.Text = Format-WireGuardRuntimeStatus -Runtime $runtime -RouteCount $result.RouteCount
            $wireGuardStatusLabel.ForeColor = if ($runtime.Online) { $KcmGreen } else { $KcmYellow }
        }
        else {
            $wireGuardStatusLabel.Text = "$interfaceName откатан. Маршруты проверены: $($result.RouteCount)."
        }

        $runtimeText = if ($null -ne $runtime) { "`r`n`r`n" + (Format-WireGuardRuntimeStatus -Runtime $runtime -RouteCount $result.RouteCount) } else { '' }
        [System.Windows.Forms.MessageBox]::Show(
            "Готово. Последнее обновление $interfaceName откатано.`r`nМаршруты до/после совпали.`r`nПеред откатом также создан новый safety-backup:`r`n$($result.BackupFolder)$runtimeText",
            'WireGuard / AmneziaWG',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    }
    catch {
        Close-KeeneticSession
        $wireGuardStatusLabel.Text = "Откат не выполнен: $($_.Exception.Message)"
        $wireGuardStatusLabel.ForeColor = $KcmRed
        [System.Windows.Forms.MessageBox]::Show(
            "Не удалось откатить последнее обновление:`r`n$($_.Exception.Message)",
            'WireGuard / AmneziaWG',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    }
    finally {
        $wireGuardRefreshButton.Enabled = $true
        $wireGuardBrowseButton.Enabled = $true
        Update-WireGuardUiState
    }
}

function Start-WireGuardConfigUpdate {
    if ($null -eq $script:LoadedWireGuardConfig) {
        [System.Windows.Forms.MessageBox]::Show('Сначала выберите НОВЫЙ .conf файл.',$AppName) | Out-Null
        return
    }

    $interfaceName = [string]$wireGuardInterfaceCombo.SelectedItem
    if ([string]::IsNullOrWhiteSpace($interfaceName)) {
        [System.Windows.Forms.MessageBox]::Show('Выберите существующий WireGuard-интерфейс.',$AppName) | Out-Null
        return
    }

    $answer = [System.Windows.Forms.MessageBox]::Show(
        "Обновить $interfaceName из '$($script:LoadedWireGuardConfig.FileName)'?`r`n`r`nПеред изменениями программа проверит .conf и сохранит safety-backup startup/running/routes.`r`nБез проверенного снимка прежнего профиля автоматический откат недоступен.`r`nЧерез HTTPS параметры передаются по RCI. В локальной сети с HTTP возможен одноразовый импорт .conf без шифрования.`r`nКонфигурация Keenetic сохраняется только после финальной проверки.",
        'WireGuard / AmneziaWG',
        [System.Windows.Forms.MessageBoxButtons]::YesNo,
        [System.Windows.Forms.MessageBoxIcon]::Question
    )
    if ($answer -ne [System.Windows.Forms.DialogResult]::Yes) { return }

    $wireGuardApplyButton.Enabled = $false
    $wireGuardRefreshButton.Enabled = $false
    $wireGuardBrowseButton.Enabled = $false
    $wireGuardBaselineButton.Enabled = $false
    $wireGuardStatusLabel.Text = "Проверяем и обновляем $interfaceName…"
    [System.Windows.Forms.Application]::DoEvents()

    try {
        $result = Apply-WireGuardConfigSafely -InterfaceName $interfaceName -Config $script:LoadedWireGuardConfig -Operation 'update'
        $warningText = ''
        if ($result.Warnings.Count -gt 0) { $warningText = "`r`n`r`nПредупреждения:`r`n- " + ($result.Warnings -join "`r`n- ") }

        $newPeerKey = Get-WireGuardConfigValue -Map $script:LoadedWireGuardConfig.Peers[0] -Name 'PublicKey'
        $runtime = $null
        try {
            if ($result.WasEnabled) { $runtime = Wait-WireGuardRuntimeStatus -InterfaceName $interfaceName -PublicKey $newPeerKey }
            else { $warningText += "`r`nИнтерфейс был выключен и остался выключенным." }
        }
        catch { Write-Log "WireGuard: статус после обновления недоступен: $($_.Exception.Message)" }

        if ($null -ne $runtime) {
            $wireGuardStatusLabel.Text = Format-WireGuardRuntimeStatus -Runtime $runtime -RouteCount $result.RouteCount
            $wireGuardStatusLabel.ForeColor = if ($runtime.Online) { $KcmGreen } else { $KcmYellow }
        }
        else {
            $wireGuardStatusLabel.Text = "$interfaceName обновлён. Маршруты проверены: $($result.RouteCount)."
            if (-not $result.WasEnabled) { $wireGuardStatusLabel.Text += ' Интерфейс выключен.' }
            $wireGuardStatusLabel.ForeColor = $KcmYellow
        }

        $runtimeText = if ($null -ne $runtime) { "`r`n`r`n" + (Format-WireGuardRuntimeStatus -Runtime $runtime -RouteCount $result.RouteCount) } else { '' }
        [System.Windows.Forms.MessageBox]::Show(
            "Готово. $interfaceName обновлён.`r`n`r`nНастройки проверены на роутере.`r`nМаршруты до/после совпали.`r`nSafety-backup:`r`n$($result.BackupFolder)$runtimeText$warningText",
            'WireGuard / AmneziaWG',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Information
        ) | Out-Null
    }
    catch {
        Close-KeeneticSession
        $wireGuardStatusLabel.Text = "Обновление отменено: $($_.Exception.Message)"
        [System.Windows.Forms.MessageBox]::Show(
            $_.Exception.Message,
            'WireGuard / AmneziaWG',
            [System.Windows.Forms.MessageBoxButtons]::OK,
            [System.Windows.Forms.MessageBoxIcon]::Error
        ) | Out-Null
    }
    finally {
        $wireGuardRefreshButton.Enabled = $true
        $wireGuardBrowseButton.Enabled = $true
        Update-WireGuardUiState
    }
}

function Save-KcmRouterAccess {
    param([PSCredential]$Credential, [string]$BaseUrl)
    $temporary = $CredentialPath + '.' + [guid]::NewGuid().ToString('N') + '.tmp'
    $urlTemp = $temporary + '.url'
    try {
        $Credential | Export-Clixml -LiteralPath $temporary -ErrorAction Stop
        Set-Content -LiteralPath $urlTemp -Value $BaseUrl -Encoding UTF8 -ErrorAction Stop
        # Workers are paused. Keep the old credential out of use during a host
        # change and restore it on failure only if the old URL is also restored.
        $oldCredential = $temporary + '.previous'
        $oldUrl = $urlTemp + '.previous'
        $urlChanged = $false
        if ([IO.File]::Exists($CredentialPath)) { [IO.File]::Move($CredentialPath, $oldCredential) }
        try {
            if ([IO.File]::Exists($RouterUrlPath)) { [IO.File]::Replace($urlTemp, $RouterUrlPath, $oldUrl) }
            else { [IO.File]::Move($urlTemp, $RouterUrlPath) }
            $urlChanged = $true
            [IO.File]::Move($temporary, $CredentialPath)
        }
        catch {
            if ($urlChanged) {
                if ([IO.File]::Exists($oldUrl)) { [IO.File]::Replace($oldUrl, $RouterUrlPath, [NullString]::Value) }
                else { [IO.File]::Delete($RouterUrlPath) }
            }
            if ([IO.File]::Exists($oldCredential)) { [IO.File]::Move($oldCredential, $CredentialPath) }
            throw
        }
        Remove-Item -LiteralPath $oldCredential,$oldUrl -Force -ErrorAction SilentlyContinue
    }
    finally {
        Remove-Item -LiteralPath $temporary,$urlTemp -Force -ErrorAction SilentlyContinue
    }
}

function Show-KeeneticCredentialDialog {
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase

    [xml]$credentialXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Доступ к Keenetic" Width="600" Height="430"
        WindowStartupLocation="CenterScreen" WindowStyle="None" ResizeMode="NoResize"
        AllowsTransparency="True" Background="Transparent" FontFamily="Segoe UI">
    <Window.Resources>
        <Style x:Key="DlgButton" TargetType="Button">
            <Setter Property="Height" Value="42"/><Setter Property="MinWidth" Value="132"/>
            <Setter Property="Foreground" Value="#F2F7FC"/><Setter Property="Background" Value="#0B1A2A"/>
            <Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontSize" Value="13.5"/><Setter Property="FontWeight" Value="SemiBold"/>
            <Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="18,0"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="Button">
                    <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10">
                        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#102A43"/><Setter TargetName="b" Property="BorderBrush" Value="#3AA9FF"/></Trigger>
                        <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#123B60"/></Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>
        <Style x:Key="DlgAccentButton" TargetType="Button" BasedOn="{StaticResource DlgButton}">
            <Setter Property="Background" Value="#0B3A68"/><Setter Property="BorderBrush" Value="#2CA6FF"/>
        </Style>
        <Style x:Key="DlgCloseButton" TargetType="Button">
            <Setter Property="Width" Value="40"/><Setter Property="Height" Value="36"/><Setter Property="Foreground" Value="#DDEAF4"/>
            <Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/><Setter Property="FontSize" Value="21"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="cb" Background="{TemplateBinding Background}" CornerRadius="8"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="cb" Property="Background" Value="#3A1620"/><Setter Property="Foreground" Value="#FFB8C2"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="cb" Property="Background" Value="#5A1D2A"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="DlgTextBox" TargetType="TextBox">
            <Setter Property="Height" Value="38"/><Setter Property="Background" Value="#071421"/><Setter Property="Foreground" Value="#F2F7FC"/>
            <Setter Property="CaretBrush" Value="#4EB4FF"/><Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,6"/><Setter Property="FontSize" Value="13.2"/>
        </Style>
        <Style x:Key="DlgPassword" TargetType="PasswordBox">
            <Setter Property="Height" Value="38"/><Setter Property="Background" Value="#071421"/><Setter Property="Foreground" Value="#F2F7FC"/>
            <Setter Property="CaretBrush" Value="#4EB4FF"/><Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,6"/><Setter Property="FontSize" Value="13.2"/>
        </Style>
    </Window.Resources>
    <Border CornerRadius="16" Background="#030B14" BorderBrush="#2A658F" BorderThickness="1">
        <Border.Effect><DropShadowEffect Color="#007ACC" BlurRadius="22" ShadowDepth="0" Opacity="0.22"/></Border.Effect>
        <Grid>
            <Grid.RowDefinitions><RowDefinition Height="50"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Grid x:Name="CredentialTitleBar" Background="#07111B">
                <TextBlock Text="Доступ к Keenetic" Margin="18,0,0,0" VerticalAlignment="Center" Foreground="#F3F7FC" FontWeight="SemiBold" FontSize="14"/>
                <Button x:Name="CredentialClose" Content="×" HorizontalAlignment="Right" Margin="0,0,8,0" Style="{StaticResource DlgCloseButton}"/>
            </Grid>
            <Grid Grid.Row="1" Margin="24,20,24,22">
                <Grid.RowDefinitions>
                    <RowDefinition Height="Auto"/><RowDefinition Height="16"/>
                    <RowDefinition Height="38"/><RowDefinition Height="7"/><RowDefinition Height="Auto"/>
                    <RowDefinition Height="16"/><RowDefinition Height="38"/><RowDefinition Height="12"/>
                    <RowDefinition Height="38"/><RowDefinition Height="8"/><RowDefinition Height="Auto"/>
                    <RowDefinition Height="18"/><RowDefinition Height="42"/>
                </Grid.RowDefinitions>
                <TextBlock Grid.Row="0" Text="Укажите локальный адрес роутера и данные администратора Keenetic." Foreground="#B9C9D8" FontSize="13.2"/>
                <Grid Grid.Row="2"><Grid.ColumnDefinitions><ColumnDefinition Width="115"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="Адрес роутера:" Foreground="#EAF2F9" VerticalAlignment="Center"/>
                    <TextBox x:Name="CredentialAddress" Grid.Column="1" Style="{StaticResource DlgTextBox}"/>
                </Grid>
                <TextBlock Grid.Row="4" Margin="115,0,0,0" Text="Введите адрес веб-интерфейса без пути /login.&#x0a;Например, https://router.example/ или 192.168.1.1:8080" Foreground="#7396B5" FontSize="11.5"/>
                <Grid Grid.Row="6"><Grid.ColumnDefinitions><ColumnDefinition Width="115"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="Логин:" Foreground="#EAF2F9" VerticalAlignment="Center"/>
                    <TextBox x:Name="CredentialLogin" Grid.Column="1" Style="{StaticResource DlgTextBox}"/>
                </Grid>
                <Grid Grid.Row="8"><Grid.ColumnDefinitions><ColumnDefinition Width="115"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                    <TextBlock Text="Пароль:" Foreground="#EAF2F9" VerticalAlignment="Center"/>
                    <PasswordBox x:Name="CredentialPassword" Grid.Column="1" Style="{StaticResource DlgPassword}"/>
                </Grid>
                <TextBlock Grid.Row="10" Text="Для прежнего адреса и логина оставьте пароль пустым, чтобы использовать сохранённый пароль (Windows DPAPI)." Foreground="#7396B5" FontSize="11.5" TextWrapping="Wrap"/>
                <Grid Grid.Row="12"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="190"/></Grid.ColumnDefinitions>
                    <Button x:Name="CredentialCancel" Grid.Column="0" HorizontalAlignment="Right" Width="132" Style="{StaticResource DlgButton}" Content="Отмена"/>
                    <Button x:Name="CredentialSave" Grid.Column="2" Style="{StaticResource DlgAccentButton}" Content="Сохранить и проверить"/>
                </Grid>
            </Grid>
        </Grid>
    </Border>
</Window>
'@

    $credentialReader = [System.Xml.XmlNodeReader]::new($credentialXaml)
    $dialog = [Windows.Markup.XamlReader]::Load($credentialReader)
    try { if ($null -ne $script:WpfMainWindow -and $script:WpfMainWindow.IsVisible) { $dialog.Owner = $script:WpfMainWindow; $dialog.WindowStartupLocation = 'CenterOwner' } } catch {}

    $addressBox = $dialog.FindName('CredentialAddress')
    $loginBox = $dialog.FindName('CredentialLogin')
    $passwordBox = $dialog.FindName('CredentialPassword')
    $saveButton = $dialog.FindName('CredentialSave')
    $cancelButton = $dialog.FindName('CredentialCancel')
    $closeButton = $dialog.FindName('CredentialClose')
    $titleBar = $dialog.FindName('CredentialTitleBar')

    $addressBox.Text = $script:RouterBaseUrl
    $loginBox.Text = 'admin'
    if (Test-Path -LiteralPath $CredentialPath) {
        try { $loginBox.Text = (Import-Clixml -LiteralPath $CredentialPath).UserName } catch {}
    }

    $titleBar.Add_MouseLeftButtonDown({ try { $dialog.DragMove() } catch {} })
    $closeButton.Add_Click({ $dialog.Close() })
    $cancelButton.Add_Click({ $dialog.Close() })

    $saveButton.Add_Click({
        if ([string]::IsNullOrWhiteSpace($addressBox.Text)) {
            [System.Windows.MessageBox]::Show('Введите адрес роутера. Пример: http://192.168.1.1:8080/',$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Warning) | Out-Null
            $addressBox.Focus(); return
        }
        if ([string]::IsNullOrWhiteSpace($loginBox.Text)) {
            [System.Windows.MessageBox]::Show('Введите логин и пароль.',$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Warning) | Out-Null
            return
        }
        try {
            $saveButton.IsEnabled = $false
            $newRouterUrl = Normalize-KeeneticBaseUrl -Value $addressBox.Text
            if ([string]::IsNullOrEmpty($passwordBox.Password)) {
                if ($newRouterUrl -ne $script:RouterBaseUrl -or -not (Test-Path -LiteralPath $CredentialPath) -or
                    -not (Test-Path -LiteralPath $RouterUrlPath) -or
                    (Normalize-KeeneticBaseUrl (Get-Content -LiteralPath $RouterUrlPath -Raw -Encoding UTF8)) -ne $newRouterUrl) {
                    throw 'Введите пароль для этого адреса Keenetic.'
                }
                $saved = Import-Clixml -LiteralPath $CredentialPath
                if ($saved.UserName -cne $loginBox.Text.Trim()) { throw 'Введите пароль для нового логина.' }
                $securePassword = $saved.Password
            } else {
                $securePassword = $passwordBox.SecurePassword
            }
            $credential = [System.Management.Automation.PSCredential]::new($loginBox.Text.Trim(),$securePassword)
            Close-KeeneticSession
            $script:RciSession = New-KeeneticSession -Credential $credential -BaseUrl $newRouterUrl
            Confirm-KcmKeeneticAccess -Client $script:RciSession.Client
            Save-KcmRouterAccess -Credential $credential -BaseUrl $newRouterUrl
            $script:RouterBaseUrl = $newRouterUrl
            [System.Windows.MessageBox]::Show(("Доступ проверен.`r`nАдрес: {0}`r`nВход: {1}" -f $newRouterUrl,$script:RciSession.Method),$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Information) | Out-Null
            $dialog.Close()
            $autoPollCheck.IsChecked = $false
            $script:WireGuardRouteCountCache = @{}
            $script:WireGuardRouteCountCacheAt = @{}
            Remove-Item -LiteralPath $WireGuardInterfaceCachePath -Force -ErrorAction SilentlyContinue
            Set-KcmWireGuardList -Names @()
            $wireGuardStatusLabel.Text = 'Доступ сохранён. Нажмите «Обновить список» для поиска интерфейсов.'
        }
        catch {
            Close-KeeneticSession
            [System.Windows.MessageBox]::Show(("Не удалось подключиться к Keenetic:`r`n{0}" -f $_.Exception.Message),$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error) | Out-Null
        }
        finally { $saveButton.IsEnabled = $true }
    })

    [void]$dialog.ShowDialog()
}

# ---------------- STATIC ROUTES MANAGER ----------------
function Convert-Ipv4MaskToPrefix {
    param([Parameter(Mandatory)][string]$Mask)
    $parts = $Mask.Trim().Split('.')
    if ($parts.Count -ne 4) { return -1 }
    $bits = ''
    foreach ($part in $parts) {
        $n = 0
        if (-not [int]::TryParse($part,[ref]$n) -or $n -lt 0 -or $n -gt 255) { return -1 }
        $bits += [Convert]::ToString($n,2).PadLeft(8,'0')
    }
    if ($bits -notmatch '^1*0*$') { return -1 }
    return @($bits.ToCharArray() | Where-Object { $_ -eq '1' }).Count
}

function Split-KeeneticRouteComment {
    param([Parameter(Mandatory)][string]$Line)
    $text = $Line.Trim()
    $idx = $text.IndexOf(' !',[StringComparison]::Ordinal)
    if ($idx -ge 0) {
        return [pscustomobject]@{
            Command = $text.Substring(0,$idx).Trim()
            Comment = $text.Substring($idx + 2).Trim()
        }
    }
    return [pscustomobject]@{ Command = $text; Comment = '' }
}

function Normalize-KeeneticRouteCommand {
    param([Parameter(Mandatory)][string]$Line)
    $split = Split-KeeneticRouteComment -Line $Line
    return (($split.Command -replace '\s+',' ').Trim()).ToLowerInvariant()
}

function Get-KeeneticRouteDeleteCommand {
    param([Parameter(Mandatory)][string]$RouteLine)
    $split = Split-KeeneticRouteComment -Line $RouteLine
    $command = ($split.Command -replace '\s+',' ').Trim()
    if ($command -notmatch '^(?i)(ip|ipv6)\s+route\s+') { throw "Не похоже на статический маршрут: $RouteLine" }
    $command = $command -replace '(?i)\s+auto(?=\s|$)',''
    $command = $command -replace '(?i)\s+reject(?=\s|$)',''
    $command = ($command -replace '\s+',' ').Trim()
    return 'no ' + $command
}

function Get-KeeneticRouteIdentity {
    param([Parameter(Mandatory)][string]$Line)
    $split = Split-KeeneticRouteComment -Line $Line
    $command = ($split.Command -replace '\s+',' ').Trim()
    if ($command -match '^(?i)no\s+(?<rest>(?:ip|ipv6)\s+route\s+.+)$') {
        $command = $Matches.rest.Trim()
    }
    if ($command -notmatch '^(?i)(ip|ipv6)\s+route\s+') { return $command.ToLowerInvariant() }
    try {
        $delete = Get-KeeneticRouteDeleteCommand -RouteLine $command
        return (($delete -replace '^no\s+','' -replace '\s+',' ').Trim()).ToLowerInvariant()
    }
    catch { return $command.ToLowerInvariant() }
}

function Convert-RouteLineToRecord {
    param(
        [Parameter(Mandatory)][string]$Line,
        [int]$Index = 0,
        [bool]$Disabled = $false
    )
    $split = Split-KeeneticRouteComment -Line $Line
    $command = ($split.Command -replace '\s+',' ').Trim()
    if ($command -notmatch '^(?<family>ip|ipv6)\s+route\s+(?<rest>.+)$') { return $null }
    $family = $Matches.family.ToLowerInvariant()
    $rest = $Matches.rest.Trim()
    if ($rest -ieq 'disable') { return $null }
    $tokens = @($rest -split '\s+' | Where-Object { $_ })
    if ($tokens.Count -lt 2) { return $null }

    $destination = $tokens[0]
    $cursor = 1
    if ($family -eq 'ip' -and $destination -ne 'default' -and $tokens.Count -gt 2) {
        $prefix = Convert-Ipv4MaskToPrefix -Mask $tokens[1]
        if ($prefix -ge 0) {
            $destination = "{0}/{1}" -f $tokens[0],$prefix
            $cursor = 2
        }
    }

    $auto = $false
    $reject = $false
    $viaParts = New-Object System.Collections.ArrayList
    for ($i=$cursor; $i -lt $tokens.Count; $i++) {
        $token = [string]$tokens[$i]
        if ($token -ieq 'auto') { $auto = $true; continue }
        if ($token -ieq 'reject') { $reject = $true; continue }
        if ($token -match '^\d+$' -and $i -eq ($tokens.Count - 1)) { continue }
        [void]$viaParts.Add($token)
    }
    $via = (@($viaParts) -join ' ')

    $familyText = 'IPv4'
    if ($family -eq 'ipv6') { $familyText = 'IPv6' }

    return [pscustomobject]@{
        Index = $Index
        Family = $familyText
        Destination = $destination
        Via = $via
        Auto = $auto
        Reject = $reject
        Disabled = $Disabled
        Comment = [string]$split.Comment
        RawLine = $Line.Trim()
        Command = $command
        DeleteCommand = Get-KeeneticRouteDeleteCommand -RouteLine $Line
    }
}

function Get-KeeneticStaticRoutesFromText {
    param([Parameter(Mandatory)][string]$ConfigText)
    $records = New-Object System.Collections.ArrayList
    $lastRecord = $null
    $index = 0
    foreach ($raw in ($ConfigText -split '\r?\n')) {
        $line = ([string]$raw).Trim()
        if ($line -match '^(?i)(ip|ipv6)\s+route\s+disable\s*$') {
            if ($null -ne $lastRecord) { $lastRecord.Disabled = $true }
            continue
        }
        if ($line -notmatch '^(?i)(ip|ipv6)\s+route\s+') { continue }
        $record = Convert-RouteLineToRecord -Line $line -Index $index
        if ($null -ne $record) {
            [void]$records.Add($record)
            $lastRecord = $record
            $index++
        }
    }
    return @($records)
}

function Get-KeeneticStaticRoutes {
    $running = Invoke-KeeneticTextGet -Path 'ci/running-config.txt'
    if ([string]::IsNullOrWhiteSpace($running) -or $running.Length -lt 200) {
        throw 'Keenetic вернул подозрительно пустой running-config.'
    }
    return @(Get-KeeneticStaticRoutesFromText -ConfigText $running)
}

function Test-Ipv4AddressText {
    param([string]$Text)
    $ip = $null
    return [Net.IPAddress]::TryParse($Text,[ref]$ip) -and $ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetwork
}

function Test-Ipv6AddressText {
    param([string]$Text)
    $ip = $null
    return [Net.IPAddress]::TryParse($Text,[ref]$ip) -and $ip.AddressFamily -eq [Net.Sockets.AddressFamily]::InterNetworkV6
}

function New-KeeneticRouteAddCommand {
    param(
        [Parameter(Mandatory)][ValidateSet('IPv4','IPv6')][string]$Family,
        [Parameter(Mandatory)][string]$Destination,
        [Parameter(Mandatory)][string]$Via,
        [bool]$Auto = $true,
        [bool]$Reject = $false,
        [string]$Comment = ''
    )
    $dest = $Destination.Trim()
    $viaText = $Via.Trim()
    if ([string]::IsNullOrWhiteSpace($dest)) { throw 'Укажите сеть/узел назначения.' }
    if ([string]::IsNullOrWhiteSpace($viaText)) { throw 'Укажите интерфейс или шлюз.' }
    if ($viaText -match '[\r\n!]') { throw 'Некорректный интерфейс/шлюз.' }

    if ($Family -eq 'IPv4') {
        if ($dest -ieq 'default') {
            $destCli = 'default'
        }
        elseif ($dest -match '/') {
            $parsed = Convert-Ipv4CidrToAddressMask -Cidr $dest
            $destCli = "{0} {1}" -f $parsed.Address,$parsed.Mask
        }
        elseif (Test-Ipv4AddressText -Text $dest) {
            $destCli = $dest
        }
        else { throw "Некорректный IPv4/CIDR: $dest" }
        $command = "ip route $destCli $viaText"
        if ($Auto) { $command += ' auto' }
        if ($Reject) { $command += ' reject' }
    }
    else {
        if ($dest -ieq 'default') { $destCli = 'default' }
        elseif ($dest -match '^(?<addr>[^/]+)/(?<prefix>\d{1,3})$') {
            if (-not (Test-Ipv6AddressText -Text $Matches.addr)) { throw "Некорректный IPv6: $($Matches.addr)" }
            $prefix = [int]$Matches.prefix
            if ($prefix -lt 0 -or $prefix -gt 128) { throw "Некорректный IPv6 prefix: $prefix" }
            $destCli = $dest
        }
        elseif (Test-Ipv6AddressText -Text $dest) { $destCli = "$dest/128" }
        else { throw "Некорректный IPv6/CIDR: $dest" }
        $command = "ipv6 route $destCli $viaText"
        if ($Auto) { $command += ' auto' }
        if ($Reject) { $command += ' reject' }
    }
    if (-not [string]::IsNullOrWhiteSpace($Comment)) {
        $cleanComment = ($Comment.Trim() -replace '[\r\n!]',' ')
        if (-not [string]::IsNullOrWhiteSpace($cleanComment)) { $command += " !$cleanComment" }
    }
    return $command
}

function Save-RouteSafetyBackup {
    param(
        [Parameter(Mandatory)][string]$Operation,
        [string[]]$Commands = @()
    )
    $stamp = Get-Date -Format 'yyyyMMdd-HHmmss-fff'
    $folder = Join-Path $RouteBackupDir $stamp
    New-Item -ItemType Directory -Path $folder -Force | Out-Null
    $startup = Invoke-KeeneticTextGet -Path 'ci/startup-config.txt'
    $running = Invoke-KeeneticTextGet -Path 'ci/running-config.txt'
    if ([string]::IsNullOrWhiteSpace($startup) -or $startup.Length -lt 200) { throw 'Не удалось получить полноценный startup-config перед изменением маршрутов.' }
    if ([string]::IsNullOrWhiteSpace($running) -or $running.Length -lt 200) { throw 'Не удалось получить полноценный running-config перед изменением маршрутов.' }
    Write-KcmProtectedText -Path (Join-Path $folder 'startup-config.txt') -Text $startup
    Write-KcmProtectedText -Path (Join-Path $folder 'running-config-before.txt') -Text $running
    [IO.File]::WriteAllLines((Join-Path $folder 'routes-before.txt'),@($running -split '\r?\n' | Where-Object { $_ -match '^\s*(?:ip|ipv6)\s+route\b' }),[Text.Encoding]::UTF8)
    [IO.File]::WriteAllLines((Join-Path $folder 'requested-commands.txt'),@($Commands),[Text.Encoding]::UTF8)
    @{ operation=$Operation; router_url=$script:RouterBaseUrl; created=(Get-Date).ToString('o') } | ConvertTo-Json | Set-Content -LiteralPath (Join-Path $folder 'meta.json') -Encoding UTF8
    return [pscustomobject]@{ Folder=$folder; RunningBefore=$running }
}

function Test-RouteCommandPresent {
    param(
        [Parameter(Mandatory)][AllowEmptyCollection()][string[]]$RouteLines,
        [Parameter(Mandatory)][string]$RouteCommand
    )
    $needle = Normalize-KeeneticRouteCommand -Line $RouteCommand
    foreach ($line in $RouteLines) {
        if ((Normalize-KeeneticRouteCommand -Line $line) -eq $needle) { return $true }
    }
    return $false
}

function Invoke-KeeneticRouteChangesSafely {
    param(
        [Parameter(Mandatory)][object[]]$Changes,
        [Parameter(Mandatory)][string]$OperationName
    )
    if ($Changes.Count -eq 0) { throw 'Нет изменений для применения.' }
    $commands = @($Changes | ForEach-Object { [string]$_.Command })
    $backup = Save-RouteSafetyBackup -Operation $OperationName -Commands $commands

    # Preflight: не допускаем дубликаты, удаления отсутствующих маршрутов и
    # противоречивые изменения до первой команды на роутере.
    $routeLinesBefore = @(
        $backup.RunningBefore -split '\r?\n' |
            Where-Object { $_ -match '^\s*(?:ip|ipv6)\s+route\b' } |
            ForEach-Object { $_.Trim() }
    )
    $seenOperations = @{}
    foreach ($change in $Changes) {
        $expectedKey = Get-KeeneticRouteIdentity -Line ([string]$change.ExpectedLine)
        $opKey = ([string]$change.Action) + '|' + $expectedKey
        if ($seenOperations.ContainsKey($opKey)) {
            throw "В одной операции маршрут повторяется несколько раз: $($change.ExpectedLine)"
        }
        $seenOperations[$opKey] = $true
        $presentBefore = $false
        foreach ($existingLine in $routeLinesBefore) {
            if ((Get-KeeneticRouteIdentity -Line $existingLine) -eq $expectedKey) { $presentBefore = $true; break }
        }
        if ($change.Action -eq 'add' -and $presentBefore) {
            throw "Маршрут уже существует; импорт остановлен до изменений: $($change.ExpectedLine)"
        }
        if ($change.Action -eq 'delete' -and -not $presentBefore) {
            throw "Маршрут для удаления уже отсутствует; операция остановлена до изменений: $($change.ExpectedLine)"
        }
    }

    $applied = New-Object System.Collections.ArrayList
    try {
        foreach ($change in $Changes) {
            Invoke-KeeneticCliCommand -Command ([string]$change.Command) -Description ([string]$change.Description) | Out-Null
            [void]$applied.Add($change)
        }
        $runningAfter = Invoke-KeeneticTextGet -Path 'ci/running-config.txt'
        $routeLinesAfter = @($runningAfter -split '\r?\n' | Where-Object { $_ -match '^\s*(?:ip|ipv6)\s+route\b' } | ForEach-Object { $_.Trim() })
        foreach ($change in $Changes) {
            if ($change.Action -eq 'add') {
                if (-not (Test-RouteCommandPresent -RouteLines $routeLinesAfter -RouteCommand ([string]$change.ExpectedLine))) {
                    throw "Маршрут не найден после добавления: $($change.ExpectedLine)"
                }
            }
            elseif ($change.Action -eq 'delete') {
                if (Test-RouteCommandPresent -RouteLines $routeLinesAfter -RouteCommand ([string]$change.ExpectedLine)) {
                    throw "Маршрут всё ещё присутствует после удаления: $($change.ExpectedLine)"
                }
            }
        }
        Write-KcmProtectedText -Path (Join-Path $backup.Folder 'running-config-after.txt') -Text $runningAfter
        Invoke-KeeneticCliCommand -Command 'system configuration save' -Description 'сохранение маршрутов' | Out-Null
        $script:WireGuardRouteCountCache = @{}
        $script:WireGuardRouteCountCacheAt = @{}
        Write-Log "Routes: операция '$OperationName' успешна, изменений: $($Changes.Count), backup: $($backup.Folder)"
        return [pscustomobject]@{ Count=$Changes.Count; BackupFolder=$backup.Folder }
    }
    catch {
        $originalError = $_.Exception.Message
        $rollbackOk = $true
        $rollbackErrors = New-Object System.Collections.ArrayList
        for ($i=$applied.Count-1; $i -ge 0; $i--) {
            $change = $applied[$i]
            foreach ($inverse in @($change.InverseCommands)) {
                if ([string]::IsNullOrWhiteSpace([string]$inverse)) { continue }
                try { Invoke-KeeneticCliCommand -Command ([string]$inverse) -Description 'rollback маршрута' | Out-Null }
                catch { $rollbackOk = $false; [void]$rollbackErrors.Add($_.Exception.Message) }
            }
        }
        if ($rollbackOk) {
            try {
                Invoke-KeeneticCliCommand -Command 'system configuration save' -Description 'сохранение rollback маршрутов' | Out-Null
                $script:WireGuardRouteCountCache = @{}
                $script:WireGuardRouteCountCacheAt = @{}
            }
            catch { $rollbackOk = $false; [void]$rollbackErrors.Add($_.Exception.Message) }
        }
        if ($rollbackOk) {
            throw "Операция с маршрутами отменена: $originalError`r`n`r`nИзменения автоматически откатились. Backup: $($backup.Folder)"
        }
        throw "Ошибка маршрутов: $originalError`r`n`r`nАвтооткат выполнен НЕ полностью: $(@($rollbackErrors) -join '; ')`r`nНЕ сохраняйте конфигурацию вручную. Исходный startup-config: $($backup.Folder)\startup-config.txt"
    }
}


function Invoke-KeeneticRouteImportInBatchesSafely {
    param(
        [Parameter(Mandatory)][object[]]$Changes,
        [System.Windows.Forms.Form]$Owner=$null,
        [string]$SourceFileName = ''
    )

    $allChanges = @($Changes)
    if ($allChanges.Count -eq 0) { throw 'Нет маршрутов для импорта.' }

    $batchSize = [int]$RouteImportBatchSize
    if ($batchSize -lt 1) { $batchSize = 950 }
    $commands = @($allChanges | ForEach-Object { [string]$_.Command })
    $backup = Save-RouteSafetyBackup -Operation 'import-batched' -Commands $commands

    # Полный preflight ДО первой команды. Уже существующие ADD-маршруты и
    # повторные ADD-строки внутри самого файла НЕ считаются ошибкой: они
    # спокойно пропускаются, а в конце показывается их количество.
    $routeLinesBefore = @(
        $backup.RunningBefore -split '\r?\n' |
            Where-Object { $_ -match '^\s*(?:ip|ipv6)\s+route\b' } |
            ForEach-Object { $_.Trim() }
    )
    $routeIdentityBefore = @{}
    foreach ($existingLine in $routeLinesBefore) {
        $routeIdentityBefore[(Get-KeeneticRouteIdentity -Line $existingLine)] = $true
    }

    $effectiveChanges = New-Object System.Collections.ArrayList
    $seenOperations = @{}
    $duplicateExistingCount = 0
    $duplicateFileCount = 0

    foreach ($change in $allChanges) {
        $expectedKey = Get-KeeneticRouteIdentity -Line ([string]$change.ExpectedLine)
        $action = [string]$change.Action
        $opKey = $action + '|' + $expectedKey
        $presentBefore = $routeIdentityBefore.ContainsKey($expectedKey)

        if ($action -eq 'add') {
            if ($presentBefore) {
                $duplicateExistingCount++
                continue
            }
            if ($seenOperations.ContainsKey($opKey)) {
                $duplicateFileCount++
                continue
            }
            $seenOperations[$opKey] = $true
            [void]$effectiveChanges.Add($change)
            continue
        }

        # Для удаления сохраняем строгую семантику: отсутствующий маршрут —
        # это не «повтор», а потенциально ошибочный BAT, поэтому останавливаемся
        # до первой команды. Повторная строка удаления также считается ошибкой.
        if ($seenOperations.ContainsKey($opKey)) {
            throw "В импортируемом файле операция удаления повторяется несколько раз: $($change.ExpectedLine)"
        }
        $seenOperations[$opKey] = $true
        if ($action -eq 'delete' -and -not $presentBefore) {
            throw "Маршрут для удаления уже отсутствует; импорт остановлен до изменений: $($change.ExpectedLine)"
        }
        [void]$effectiveChanges.Add($change)
    }

    $allChanges = @($effectiveChanges)
    $duplicateCount = $duplicateExistingCount + $duplicateFileCount
    $batchCount = if ($allChanges.Count -gt 0) { [int][Math]::Ceiling($allChanges.Count / [double]$batchSize) } else { 0 }

    # Сохраняем разбиение рядом с safety-backup. В партии попадают только
    # реально применяемые маршруты; уже существующие/повторные строки туда не пишутся.
    $partsDir = Join-Path $backup.Folder 'import-parts'
    New-Item -ItemType Directory -Path $partsDir -Force | Out-Null
    for ($batchIndex = 0; $batchIndex -lt $batchCount; $batchIndex++) {
        $start = $batchIndex * $batchSize
        $count = [Math]::Min($batchSize, $allChanges.Count - $start)
        $part = @($allChanges[$start..($start + $count - 1)])
        $sourceExt = [IO.Path]::GetExtension($SourceFileName).ToLowerInvariant()
        $partExt = if ($sourceExt -eq '.bat' -or $sourceExt -eq '.cmd') { '.bat' } else { '.txt' }
        $partPath = Join-Path $partsDir (('part-{0:D3}-of-{1:D3}' -f ($batchIndex + 1),$batchCount) + $partExt)
        $partLines = New-Object System.Collections.ArrayList
        if ($partExt -eq '.bat') {
            [void]$partLines.Add('@echo off')
            [void]$partLines.Add(('rem Auto-split by Keenetic Config Manager; source: {0}' -f $SourceFileName))
            [void]$partLines.Add(('rem Batch {0}/{1}; routes: {2}; max batch size: {3}' -f ($batchIndex + 1),$batchCount,$count,$batchSize))
        }
        else {
            [void]$partLines.Add(('# Auto-split by Keenetic Config Manager; source: {0}' -f $SourceFileName))
            [void]$partLines.Add(('# Batch {0}/{1}; routes: {2}; max batch size: {3}' -f ($batchIndex + 1),$batchCount,$count,$batchSize))
        }
        foreach ($change in $part) {
            $sourceLine = Get-NamedPropertyValue -Object $change -Name 'SourceLine'
            if ([string]::IsNullOrWhiteSpace([string]$sourceLine)) { $sourceLine = [string]$change.Command }
            [void]$partLines.Add([string]$sourceLine)
        }
        [IO.File]::WriteAllLines($partPath,@($partLines),[Text.Encoding]::UTF8)
    }

    if ($allChanges.Count -eq 0) {
        Write-Log "Routes import: изменений нет. Все ADD-маршруты уже существовали/повторялись. Повторов: $duplicateCount (на роутере: $duplicateExistingCount, в файле: $duplicateFileCount)."
        return [pscustomobject]@{
            Count = 0
            DuplicateCount = $duplicateCount
            DuplicateExistingCount = $duplicateExistingCount
            DuplicateFileCount = $duplicateFileCount
            BatchCount = 0
            BatchSize = $batchSize
            BackupFolder = $backup.Folder
            PartsFolder = $partsDir
        }
    }

    $progress = [System.Windows.Forms.Form]::new()
    $progress.Text = 'Импорт маршрутов'
    $progress.ClientSize = [System.Drawing.Size]::new(560,160)
    $progress.FormBorderStyle = 'FixedDialog'
    $progress.MaximizeBox = $false
    $progress.MinimizeBox = $false
    $progress.StartPosition = 'CenterParent'
    if ($null -ne $script:AppIcon) { $progress.Icon=$script:AppIcon; $progress.ShowIcon=$true }
    $progressLabel = [System.Windows.Forms.Label]::new()
    $progressLabel.Location = [System.Drawing.Point]::new(20,20)
    $progressLabel.Size = [System.Drawing.Size]::new(520,48)
    $progress.Controls.Add($progressLabel)
    $progressBar = [System.Windows.Forms.ProgressBar]::new()
    $progressBar.Location = [System.Drawing.Point]::new(20,78)
    $progressBar.Size = [System.Drawing.Size]::new(520,26)
    $progressBar.Minimum = 0
    $progressBar.Maximum = $allChanges.Count
    $progress.Controls.Add($progressBar)
    $progressHint = [System.Windows.Forms.Label]::new()
    $progressHint.Text = "Партии до $batchSize маршрутов. Следующая начинается только после проверки текущей."
    $progressHint.ForeColor = $KcmMuted
    $progressHint.Location = [System.Drawing.Point]::new(20,115)
    $progressHint.Size = [System.Drawing.Size]::new(520,28)
    $progress.Controls.Add($progressHint)

    $applied = New-Object System.Collections.ArrayList
    try {
        Apply-KcmTheme -Root $progress
        Apply-KcmFormChrome -Form $progress
        if ($null -ne $Owner) { $progress.Show($Owner) } else { $progress.StartPosition='CenterScreen'; $progress.Show() }
        [System.Windows.Forms.Application]::DoEvents()

        for ($batchIndex = 0; $batchIndex -lt $batchCount; $batchIndex++) {
            $start = $batchIndex * $batchSize
            $count = [Math]::Min($batchSize, $allChanges.Count - $start)
            $end = $start + $count - 1
            $batch = @($allChanges[$start..$end])

            for ($localIndex = 0; $localIndex -lt $batch.Count; $localIndex++) {
                $globalNumber = $start + $localIndex + 1
                $progressLabel.Text = "Пакет $($batchIndex + 1)/$batchCount — маршрут $($localIndex + 1)/$($batch.Count)`r`nВсего: $globalNumber/$($allChanges.Count)"
                $progressBar.Value = [Math]::Min($globalNumber - 1,$progressBar.Maximum)
                [System.Windows.Forms.Application]::DoEvents()

                $change = $batch[$localIndex]
                Invoke-KeeneticCliCommand -Command ([string]$change.Command) -Description ("импорт маршрутов, пакет {0}/{1}" -f ($batchIndex + 1),$batchCount) | Out-Null
                [void]$applied.Add($change)
            }

            # Проверяем только что завершённую партию до перехода к следующей.
            $progressLabel.Text = "Пакет $($batchIndex + 1)/$batchCount загружен. Проверяем маршруты..."
            [System.Windows.Forms.Application]::DoEvents()
            $runningAfterBatch = Invoke-KeeneticTextGet -Path 'ci/running-config.txt'
            $routeLinesAfterBatch = @($runningAfterBatch -split '\r?\n' | Where-Object { $_ -match '^\s*(?:ip|ipv6)\s+route\b' } | ForEach-Object { $_.Trim() })
            $routeNormalizedAfterBatch = @{}
            foreach ($routeLine in $routeLinesAfterBatch) { $routeNormalizedAfterBatch[(Normalize-KeeneticRouteCommand -Line $routeLine)] = $true }
            foreach ($change in $batch) {
                $normalizedExpected = Normalize-KeeneticRouteCommand -Line ([string]$change.ExpectedLine)
                $isPresent = $routeNormalizedAfterBatch.ContainsKey($normalizedExpected)
                if ($change.Action -eq 'add' -and -not $isPresent) {
                    throw "Пакет $($batchIndex + 1)/$($batchCount): маршрут не найден после добавления: $($change.ExpectedLine)"
                }
                elseif ($change.Action -eq 'delete' -and $isPresent) {
                    throw "Пакет $($batchIndex + 1)/$($batchCount): маршрут всё ещё присутствует после удаления: $($change.ExpectedLine)"
                }
            }
            Write-KcmProtectedText -Path (Join-Path $backup.Folder ('running-config-after-batch-{0:D3}.txt' -f ($batchIndex + 1))) -Text $runningAfterBatch
            Write-Log "Routes import: пакет $($batchIndex + 1)/$batchCount OK, маршрутов: $count."
            $progressBar.Value = [Math]::Min($end + 1,$progressBar.Maximum)
            $progressLabel.Text = "Пакет $($batchIndex + 1)/$batchCount — OK ✓`r`nПрименено: $($end + 1)/$($allChanges.Count)"
            [System.Windows.Forms.Application]::DoEvents()
        }

        # Финальная проверка всей операции и единственное сохранение startup-config.
        $runningAfter = Invoke-KeeneticTextGet -Path 'ci/running-config.txt'
        $routeLinesAfter = @($runningAfter -split '\r?\n' | Where-Object { $_ -match '^\s*(?:ip|ipv6)\s+route\b' } | ForEach-Object { $_.Trim() })
        $routeNormalizedAfter = @{}
        foreach ($routeLine in $routeLinesAfter) { $routeNormalizedAfter[(Normalize-KeeneticRouteCommand -Line $routeLine)] = $true }
        foreach ($change in $allChanges) {
            $normalizedExpected = Normalize-KeeneticRouteCommand -Line ([string]$change.ExpectedLine)
            $isPresent = $routeNormalizedAfter.ContainsKey($normalizedExpected)
            if ($change.Action -eq 'add' -and -not $isPresent) {
                throw "Финальная проверка: маршрут не найден: $($change.ExpectedLine)"
            }
            elseif ($change.Action -eq 'delete' -and $isPresent) {
                throw "Финальная проверка: удалённый маршрут снова присутствует: $($change.ExpectedLine)"
            }
        }
        Write-KcmProtectedText -Path (Join-Path $backup.Folder 'running-config-after.txt') -Text $runningAfter
        Invoke-KeeneticCliCommand -Command 'system configuration save' -Description 'сохранение пакетного импорта маршрутов' | Out-Null
        $script:WireGuardRouteCountCache = @{}
        $script:WireGuardRouteCountCacheAt = @{}
        Write-Log "Routes import: завершено успешно. Добавлено/применено: $($allChanges.Count), повторов пропущено: $duplicateCount (на роутере: $duplicateExistingCount, в файле: $duplicateFileCount), пакетов: $batchCount, backup: $($backup.Folder)"
        return [pscustomobject]@{
            Count = $allChanges.Count
            DuplicateCount = $duplicateCount
            DuplicateExistingCount = $duplicateExistingCount
            DuplicateFileCount = $duplicateFileCount
            BatchCount = $batchCount
            BatchSize = $batchSize
            BackupFolder = $backup.Folder
            PartsFolder = $partsDir
        }
    }
    catch {
        $originalError = $_.Exception.Message
        $rollbackOk = $true
        $rollbackErrors = New-Object System.Collections.ArrayList
        if ($null -ne $progressLabel) {
            $progressLabel.Text = "Ошибка. Выполняется откат $($applied.Count) применённых изменений..."
            [System.Windows.Forms.Application]::DoEvents()
        }
        for ($i=$applied.Count-1; $i -ge 0; $i--) {
            $change = $applied[$i]
            foreach ($inverse in @($change.InverseCommands)) {
                if ([string]::IsNullOrWhiteSpace([string]$inverse)) { continue }
                try { Invoke-KeeneticCliCommand -Command ([string]$inverse) -Description 'rollback пакетного импорта маршрутов' | Out-Null }
                catch { $rollbackOk=$false; [void]$rollbackErrors.Add($_.Exception.Message) }
            }
            if (($i % 25) -eq 0) { [System.Windows.Forms.Application]::DoEvents() }
        }
        if ($rollbackOk) {
            try {
                Invoke-KeeneticCliCommand -Command 'system configuration save' -Description 'сохранение rollback пакетного импорта' | Out-Null
                $script:WireGuardRouteCountCache = @{}
                $script:WireGuardRouteCountCacheAt = @{}
            }
            catch { $rollbackOk=$false; [void]$rollbackErrors.Add($_.Exception.Message) }
        }
        if ($rollbackOk) {
            throw "Пакетный импорт остановлен: $originalError`r`n`r`nВсе применённые партии автоматически откатились. Backup: $($backup.Folder)"
        }
        throw "Пакетный импорт остановлен: $originalError`r`n`r`nАвтооткат выполнен НЕ полностью: $(@($rollbackErrors) -join '; ')`r`nИсходный startup-config: $($backup.Folder)\startup-config.txt"
    }
    finally {
        if ($null -ne $progress) { $progress.Close(); $progress.Dispose() }
    }
}

function Convert-WindowsRouteLineToChange {
    param(
        [Parameter(Mandatory)][string]$Line,
        [Parameter(Mandatory)][AllowEmptyString()][string]$DefaultInterface,
        [bool]$Auto = $true,
        [bool]$Reject = $false,
        [string]$Comment = '',
        [object[]]$CurrentRoutes = @()
    )
    $text = ($Line.Trim() -replace '(?i)\s+(?:1>|2>|>)\s*[^\s]+.*$','').Trim()
    $deleteByDash = $false
    if ($text.StartsWith('-')) { $deleteByDash=$true; $text=$text.Substring(1).Trim() }
    if ($text -notmatch '^(?i)route(?:\.exe)?\s+(?:-p\s+)?(?<action>add|delete|del)\s+(?<dest>\S+)(?:\s+mask\s+(?<mask>\S+))?(?:\s+(?<gateway>\S+))?(?<tail>.*)$') { return $null }
    $action = $Matches.action.ToLowerInvariant()
    if ($deleteByDash) { $action = 'delete' }
    $dest = $Matches.dest
    $mask = [string]$Matches.mask
    $gateway = [string]$Matches.gateway
    if ($gateway -match '^(?i)metric$|^if$') { $gateway='' }
    $via = $gateway
    if ([string]::IsNullOrWhiteSpace($via) -or $via -eq '0.0.0.0') { $via = $DefaultInterface }
    if ([string]::IsNullOrWhiteSpace($via)) { throw "Для строки '$Line' нужен целевой интерфейс." }
    $destination = $dest
    if (-not [string]::IsNullOrWhiteSpace($mask)) {
        $prefix = Convert-Ipv4MaskToPrefix -Mask $mask
        if ($prefix -lt 0) { throw "Некорректная маска '$mask' в строке '$Line'." }
        $destination = "$dest/$prefix"
    }
    $addCommand = New-KeeneticRouteAddCommand -Family IPv4 -Destination $destination -Via $via -Auto:$Auto -Reject:$Reject -Comment $Comment
    $addRecord = Convert-RouteLineToRecord -Line $addCommand
    if ($action -eq 'add') {
        return [pscustomobject]@{
            Action='add'; Command=$addCommand; ExpectedLine=$addCommand; InverseCommands=@($addRecord.DeleteCommand); Description='импорт IPv4 маршрута'
        }
    }
    $candidate = $null
    foreach ($route in $CurrentRoutes) {
        if ((Normalize-KeeneticRouteCommand -Line $route.DeleteCommand) -eq (Normalize-KeeneticRouteCommand -Line $addRecord.DeleteCommand)) { $candidate=$route; break }
    }
    if ($null -eq $candidate) {
        # Попытка более мягкого совпадения по destination/via.
        foreach ($route in $CurrentRoutes) {
            if ($route.Family -eq 'IPv4' -and $route.Destination -eq $addRecord.Destination -and $route.Via -eq $addRecord.Via) { $candidate=$route; break }
        }
    }
    if ($null -eq $candidate) { throw "Не найден точный существующий маршрут для удаления из строки '$Line'." }
    $inverse = New-Object System.Collections.ArrayList
    [void]$inverse.Add($candidate.RawLine)
    if ($candidate.Disabled) { [void]$inverse.Add('ip route disable') }
    return [pscustomobject]@{
        Action='delete'; Command=$candidate.DeleteCommand; ExpectedLine=$candidate.RawLine; InverseCommands=@($inverse); Description='импорт удаления IPv4 маршрута'
    }
}

function Convert-KeeneticRouteImportLineToChange {
    param(
        [Parameter(Mandatory)][string]$Line,
        [Parameter(Mandatory)][AllowEmptyString()][string]$DefaultInterface,
        [bool]$Auto = $true,
        [bool]$Reject = $false,
        [string]$Comment = '',
        [object[]]$CurrentRoutes = @()
    )
    $text = $Line.Trim()
    if ([string]::IsNullOrWhiteSpace($text)) { return $null }
    if ($text -match '^(?i)(@?echo\b|rem\b|::|#|;|pause\b|cls\b|chcp\b|set\b)') { return $null }

    $win = Convert-WindowsRouteLineToChange -Line $text -DefaultInterface $DefaultInterface -Auto:$Auto -Reject:$Reject -Comment $Comment -CurrentRoutes $CurrentRoutes
    if ($null -ne $win) { return $win }

    if ($text -match '^(?i)(?<no>no\s+)?(?<family>ip|ipv6)\s+route\s+') {
        $isDelete = -not [string]::IsNullOrWhiteSpace([string]$Matches.no)
        if ($text -match '^(?i)(ip|ipv6)\s+route\s+disable\s*$') { throw 'Отдельная строка route disable без привязанного маршрута не импортируется.' }
        if (-not $isDelete) {
            $record = Convert-RouteLineToRecord -Line $text
            if ($null -eq $record) { throw "Не удалось разобрать Keenetic route: $text" }
            return [pscustomobject]@{ Action='add'; Command=$text; ExpectedLine=$text; InverseCommands=@($record.DeleteCommand); Description='импорт Keenetic route' }
        }
        $normalizedDelete = Normalize-KeeneticRouteCommand -Line $text
        $candidate = $null
        foreach ($route in $CurrentRoutes) {
            if ((Normalize-KeeneticRouteCommand -Line $route.DeleteCommand) -eq $normalizedDelete) { $candidate=$route; break }
        }
        if ($null -eq $candidate) { throw "Не найден существующий маршрут для '$text'." }
        $inverse = New-Object System.Collections.ArrayList
        [void]$inverse.Add($candidate.RawLine)
        if ($candidate.Disabled) { [void]$inverse.Add("$($candidate.Command.Split(' ')[0]) route disable") }
        return [pscustomobject]@{ Action='delete'; Command=$text; ExpectedLine=$candidate.RawLine; InverseCommands=@($inverse); Description='импорт удаления Keenetic route' }
    }

    # Простой список IP/CIDR: отправляем через выбранный интерфейс.
    if ($text -match '^[0-9a-fA-F:.]+(?:/\d{1,3})?$') {
        $family = if ($text.Contains(':')) { 'IPv6' } else { 'IPv4' }
        if ([string]::IsNullOrWhiteSpace($DefaultInterface)) { throw "Для списка IP/CIDR выберите интерфейс назначения (строка '$text')." }
        $addCommand = New-KeeneticRouteAddCommand -Family $family -Destination $text -Via $DefaultInterface -Auto:$Auto -Reject:$Reject -Comment $Comment
        $record = Convert-RouteLineToRecord -Line $addCommand
        return [pscustomobject]@{ Action='add'; Command=$addCommand; ExpectedLine=$addCommand; InverseCommands=@($record.DeleteCommand); Description='импорт IP/CIDR' }
    }
    throw "Неподдерживаемая строка: $text"
}

function Show-RouteAddDialog {
    param($Owner=$null,[string[]]$InterfaceHints=@())
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    [xml]$addXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Добавить статический маршрут" Width="620" Height="500" WindowStyle="None" ResizeMode="NoResize"
        AllowsTransparency="True" Background="Transparent" WindowStartupLocation="CenterScreen" FontFamily="Segoe UI">
    <Window.Resources>
        <Style x:Key="DlgButton" TargetType="Button">
            <Setter Property="Height" Value="42"/><Setter Property="MinWidth" Value="120"/><Setter Property="Foreground" Value="#F2F7FC"/><Setter Property="Background" Value="#0B1A2A"/><Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/><Setter Property="FontSize" Value="13.2"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Padding" Value="18,0"/>
            <Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#102A43"/><Setter TargetName="b" Property="BorderBrush" Value="#3AA9FF"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#153B5D"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter>
        </Style>
        <Style x:Key="DlgAccent" TargetType="Button" BasedOn="{StaticResource DlgButton}"><Setter Property="Background" Value="#0B3A68"/><Setter Property="BorderBrush" Value="#2CA6FF"/></Style>
        <Style x:Key="DlgText" TargetType="TextBox"><Setter Property="Height" Value="38"/><Setter Property="Background" Value="#071421"/><Setter Property="Foreground" Value="#F0F6FB"/><Setter Property="CaretBrush" Value="#4FB5FF"/><Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="10,6"/></Style>
        <Style x:Key="DlgCheck" TargetType="CheckBox">
            <Setter Property="Foreground" Value="#F0F6FB"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <Grid Background="Transparent">
                            <Grid.ColumnDefinitions><ColumnDefinition Width="22"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                            <Border x:Name="CheckBoxBorder" Width="16" Height="16" HorizontalAlignment="Left" VerticalAlignment="Center" Background="#071421" BorderBrush="#315C80" BorderThickness="1" CornerRadius="3">
                                <TextBlock x:Name="CheckMark" Text="✓" Foreground="#FFFFFF" FontWeight="Bold" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-1,0,0" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Grid.Column="1" Margin="4,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="CheckBoxBorder" Property="BorderBrush" Value="#4DB7FF"/><Setter TargetName="CheckBoxBorder" Property="Background" Value="#0D2134"/></Trigger>
                            <Trigger Property="IsChecked" Value="True"><Setter TargetName="CheckBoxBorder" Property="Background" Value="#0E5A93"/><Setter TargetName="CheckBoxBorder" Property="BorderBrush" Value="#59BEFF"/><Setter TargetName="CheckMark" Property="Visibility" Value="Visible"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>


        <Style x:Key="DlgCombo" TargetType="ComboBox">
            <Setter Property="Height" Value="38"/>
            <Setter Property="Background" Value="#071421"/>
            <Setter Property="Foreground" Value="#F0F6FB"/>
            <Setter Property="BorderBrush" Value="#315C80"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,4"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="ItemContainerStyle">
                <Setter.Value>
                    <Style TargetType="ComboBoxItem">
                        <Setter Property="Foreground" Value="#F0F6FB"/>
                        <Setter Property="Background" Value="Transparent"/>
                        <Setter Property="Padding" Value="10,7"/>
                        <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                        <Setter Property="Template">
                            <Setter.Value>
                                <ControlTemplate TargetType="ComboBoxItem">
                                    <Border x:Name="ItemBg" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                                        <ContentPresenter VerticalAlignment="Center"/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="ItemBg" Property="Background" Value="#153654"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
                                        <Trigger Property="IsSelected" Value="True"><Setter TargetName="ItemBg" Property="Background" Value="#0E4B79"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Setter.Value>
                        </Setter>
                    </Style>
                </Setter.Value>
            </Setter>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <Border x:Name="ComboBd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8"/>
                            <ContentPresenter x:Name="ContentSite" Margin="10,0,38,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}"/>
                            <TextBox x:Name="PART_EditableTextBox" Margin="10,0,38,0" VerticalContentAlignment="Center" Background="Transparent" BorderThickness="0" Foreground="#F0F6FB" CaretBrush="#4FB5FF" Visibility="Hidden" Focusable="True"/>
                            <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" Foreground="#9FC9EC" HorizontalAlignment="Right" Margin="0,0,13,0" VerticalAlignment="Center" FontSize="11" IsHitTestVisible="False"/>
                            <ToggleButton Background="Transparent" BorderThickness="0" Focusable="False" IsChecked="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}">
                                <ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border Background="Transparent"/></ControlTemplate></ToggleButton.Template>
                            </ToggleButton>
                            <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border Background="#091827" BorderBrush="#2D638F" BorderThickness="1" CornerRadius="8" Margin="0,4,0,0" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                                    <ScrollViewer Margin="4" MaxHeight="280"><StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEditable" Value="True"><Setter TargetName="ContentSite" Property="Visibility" Value="Hidden"/><Setter TargetName="PART_EditableTextBox" Property="Visibility" Value="Visible"/></Trigger>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ComboBd" Property="BorderBrush" Value="#3CA9FF"/><Setter TargetName="ComboBd" Property="Background" Value="#0D2134"/></Trigger>
                            <Trigger Property="IsDropDownOpen" Value="True"><Setter TargetName="ComboBd" Property="BorderBrush" Value="#47B5FF"/><Setter TargetName="ComboBd" Property="Background" Value="#0D2134"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border CornerRadius="16" Background="#030B14" BorderBrush="#2A658F" BorderThickness="1">
      <Grid>
        <Grid.RowDefinitions><RowDefinition Height="50"/><RowDefinition Height="*"/></Grid.RowDefinitions>
        <Grid x:Name="TitleBar" Background="#07111B"><TextBlock Text="Добавить статический маршрут" Margin="18,0,0,0" VerticalAlignment="Center" Foreground="#F3F7FC" FontWeight="SemiBold" FontSize="14"/><Button x:Name="CloseBtn" Content="×" Width="40" Height="36" HorizontalAlignment="Right" Margin="0,0,8,0" Background="Transparent" BorderThickness="0" Foreground="#DDEAF4" FontSize="21" Cursor="Hand">
                    <Button.Template><ControlTemplate TargetType="Button"><Border x:Name="cb" Background="{TemplateBinding Background}" CornerRadius="8"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="cb" Property="Background" Value="#3A1620"/><Setter Property="Foreground" Value="#FFB8C2"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="cb" Property="Background" Value="#5A1D2A"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>
                </Button></Grid>
        <Grid Grid.Row="1" Margin="24,20,24,22">
          <Grid.RowDefinitions><RowDefinition Height="42"/><RowDefinition Height="12"/><RowDefinition Height="42"/><RowDefinition Height="34"/><RowDefinition Height="42"/><RowDefinition Height="12"/><RowDefinition Height="42"/><RowDefinition Height="14"/><RowDefinition Height="Auto"/><RowDefinition Height="14"/><RowDefinition Height="42"/></Grid.RowDefinitions>
          <Grid Grid.Row="0"><Grid.ColumnDefinitions><ColumnDefinition Width="125"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="Тип:" Foreground="#EAF2F9" VerticalAlignment="Center"/><ComboBox x:Name="Family" Grid.Column="1" Style="{StaticResource DlgCombo}"/></Grid>
          <Grid Grid.Row="2"><Grid.ColumnDefinitions><ColumnDefinition Width="125"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="Сеть / узел:" Foreground="#EAF2F9" VerticalAlignment="Center"/><TextBox x:Name="Destination" Grid.Column="1" Style="{StaticResource DlgText}"/></Grid>
          <TextBlock Grid.Row="3" Margin="125,4,0,0" Text="Пример: 142.250.0.0/16, 8.8.8.8, 2001:db8::/32 или default" Foreground="#7396B5" FontSize="11.5"/>
          <Grid Grid.Row="4"><Grid.ColumnDefinitions><ColumnDefinition Width="125"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="Интерфейс / шлюз:" Foreground="#EAF2F9" VerticalAlignment="Center"/><ComboBox x:Name="Via" Grid.Column="1" Style="{StaticResource DlgCombo}" IsEditable="True" IsTextSearchEnabled="False"/></Grid>
          <Grid Grid.Row="6"><Grid.ColumnDefinitions><ColumnDefinition Width="125"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="Описание:" Foreground="#EAF2F9" VerticalAlignment="Center"/><TextBox x:Name="Comment" Grid.Column="1" Style="{StaticResource DlgText}"/></Grid>
          <StackPanel Grid.Row="8" Margin="125,0,0,0"><CheckBox x:Name="Auto" Style="{StaticResource DlgCheck}" Content="Автоматический маршрут (auto)" IsChecked="True" Margin="0,0,0,10"/><CheckBox x:Name="Reject" Style="{StaticResource DlgCheck}" Content="Эксклюзивный маршрут (reject)"/></StackPanel>
          <Grid Grid.Row="10"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="130"/></Grid.ColumnDefinitions><Button x:Name="Cancel" Grid.Column="0" HorizontalAlignment="Right" Width="120" Style="{StaticResource DlgButton}" Content="Отмена"/><Button x:Name="Add" Grid.Column="2" Style="{StaticResource DlgAccent}" Content="Добавить"/></Grid>
        </Grid>
      </Grid>
    </Border>
</Window>
'@
    $reader=[System.Xml.XmlNodeReader]::new($addXaml);$dialog=[Windows.Markup.XamlReader]::Load($reader)
    try { if($null -ne $script:WpfRouteManagerWindow -and $script:WpfRouteManagerWindow.IsVisible){$dialog.Owner=$script:WpfRouteManagerWindow;$dialog.WindowStartupLocation='CenterOwner'} } catch {}
    $family=$dialog.FindName('Family');[void]$family.Items.Add('IPv4');[void]$family.Items.Add('IPv6');$family.SelectedIndex=0
    $dest=$dialog.FindName('Destination');$via=$dialog.FindName('Via');$comment=$dialog.FindName('Comment');$auto=$dialog.FindName('Auto');$reject=$dialog.FindName('Reject')
    foreach($x in $InterfaceHints){if(-not [string]::IsNullOrWhiteSpace($x)){[void]$via.Items.Add($x)}}
    $title=$dialog.FindName('TitleBar');$close=$dialog.FindName('CloseBtn');$cancel=$dialog.FindName('Cancel');$ok=$dialog.FindName('Add');$dialog.Tag=$null
    $title.Add_MouseLeftButtonDown({try{$dialog.DragMove()}catch{}});$close.Add_Click({$dialog.Close()});$cancel.Add_Click({$dialog.Close()})
    $ok.Add_Click({try{$cmd=New-KeeneticRouteAddCommand -Family ([string]$family.SelectedItem) -Destination $dest.Text -Via $via.Text -Auto:([bool]$auto.IsChecked) -Reject:([bool]$reject.IsChecked) -Comment $comment.Text;$record=Convert-RouteLineToRecord -Line $cmd;$dialog.Tag=[pscustomobject]@{Action='add';Command=$cmd;ExpectedLine=$cmd;InverseCommands=@($record.DeleteCommand);Description='добавление статического маршрута'};$dialog.DialogResult=$true}catch{[System.Windows.MessageBox]::Show($dialog,$_.Exception.Message,$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Warning)|Out-Null}})
    $r=$dialog.ShowDialog();if($r -eq $true){return $dialog.Tag};return $null
}


function Show-RouteImportOptionsDialog {
    param($Owner=$null,[string[]]$InterfaceHints=@(),[string]$SuggestedInterface='')
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    [xml]$impXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Импорт маршрутов" Width="640" Height="450" WindowStyle="None" ResizeMode="NoResize" AllowsTransparency="True" Background="Transparent" WindowStartupLocation="CenterScreen" FontFamily="Segoe UI">
    <Window.Resources>
        <Style x:Key="DlgButton" TargetType="Button"><Setter Property="Height" Value="42"/><Setter Property="MinWidth" Value="120"/><Setter Property="Foreground" Value="#F2F7FC"/><Setter Property="Background" Value="#0B1A2A"/><Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/><Setter Property="FontSize" Value="13.2"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#102A43"/><Setter TargetName="b" Property="BorderBrush" Value="#3AA9FF"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
        <Style x:Key="DlgAccent" TargetType="Button" BasedOn="{StaticResource DlgButton}"><Setter Property="Background" Value="#0B3A68"/><Setter Property="BorderBrush" Value="#2CA6FF"/></Style>
        <Style x:Key="DlgText" TargetType="TextBox"><Setter Property="Height" Value="38"/><Setter Property="Background" Value="#071421"/><Setter Property="Foreground" Value="#F0F6FB"/><Setter Property="CaretBrush" Value="#4FB5FF"/><Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="10,6"/></Style>
        <Style x:Key="DlgCheck" TargetType="CheckBox">
            <Setter Property="Foreground" Value="#F0F6FB"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="VerticalContentAlignment" Value="Center"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="CheckBox">
                        <Grid Background="Transparent">
                            <Grid.ColumnDefinitions><ColumnDefinition Width="22"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                            <Border x:Name="CheckBoxBorder" Width="16" Height="16" HorizontalAlignment="Left" VerticalAlignment="Center" Background="#071421" BorderBrush="#315C80" BorderThickness="1" CornerRadius="3">
                                <TextBlock x:Name="CheckMark" Text="✓" Foreground="#FFFFFF" FontWeight="Bold" FontSize="12" HorizontalAlignment="Center" VerticalAlignment="Center" Margin="0,-1,0,0" Visibility="Collapsed"/>
                            </Border>
                            <ContentPresenter Grid.Column="1" Margin="4,0,0,0" VerticalAlignment="Center" RecognizesAccessKey="True"/>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="CheckBoxBorder" Property="BorderBrush" Value="#4DB7FF"/><Setter TargetName="CheckBoxBorder" Property="Background" Value="#0D2134"/></Trigger>
                            <Trigger Property="IsChecked" Value="True"><Setter TargetName="CheckBoxBorder" Property="Background" Value="#0E5A93"/><Setter TargetName="CheckBoxBorder" Property="BorderBrush" Value="#59BEFF"/><Setter TargetName="CheckMark" Property="Visibility" Value="Visible"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter Property="Opacity" Value="0.45"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>


        <Style x:Key="DlgCombo" TargetType="ComboBox">
            <Setter Property="Height" Value="38"/>
            <Setter Property="Background" Value="#071421"/>
            <Setter Property="Foreground" Value="#F0F6FB"/>
            <Setter Property="BorderBrush" Value="#315C80"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,4"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="ItemContainerStyle">
                <Setter.Value>
                    <Style TargetType="ComboBoxItem">
                        <Setter Property="Foreground" Value="#F0F6FB"/>
                        <Setter Property="Background" Value="Transparent"/>
                        <Setter Property="Padding" Value="10,7"/>
                        <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                        <Setter Property="Template">
                            <Setter.Value>
                                <ControlTemplate TargetType="ComboBoxItem">
                                    <Border x:Name="ItemBg" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                                        <ContentPresenter VerticalAlignment="Center"/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="ItemBg" Property="Background" Value="#153654"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
                                        <Trigger Property="IsSelected" Value="True"><Setter TargetName="ItemBg" Property="Background" Value="#0E4B79"/><Setter Property="Foreground" Value="#FFFFFF"/></Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Setter.Value>
                        </Setter>
                    </Style>
                </Setter.Value>
            </Setter>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <Border x:Name="ComboBd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8"/>
                            <ContentPresenter x:Name="ContentSite" Margin="10,0,38,0" VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}"/>
                            <TextBox x:Name="PART_EditableTextBox" Margin="10,0,38,0" VerticalContentAlignment="Center" Background="Transparent" BorderThickness="0" Foreground="#F0F6FB" CaretBrush="#4FB5FF" Visibility="Hidden" Focusable="True"/>
                            <TextBlock Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" Foreground="#9FC9EC" HorizontalAlignment="Right" Margin="0,0,13,0" VerticalAlignment="Center" FontSize="11" IsHitTestVisible="False"/>
                            <ToggleButton Background="Transparent" BorderThickness="0" Focusable="False" IsChecked="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}">
                                <ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border Background="Transparent"/></ControlTemplate></ToggleButton.Template>
                            </ToggleButton>
                            <Popup x:Name="PART_Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border Background="#091827" BorderBrush="#2D638F" BorderThickness="1" CornerRadius="8" Margin="0,4,0,0" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                                    <ScrollViewer Margin="4" MaxHeight="280"><StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsEditable" Value="True"><Setter TargetName="ContentSite" Property="Visibility" Value="Hidden"/><Setter TargetName="PART_EditableTextBox" Property="Visibility" Value="Visible"/></Trigger>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ComboBd" Property="BorderBrush" Value="#3CA9FF"/><Setter TargetName="ComboBd" Property="Background" Value="#0D2134"/></Trigger>
                            <Trigger Property="IsDropDownOpen" Value="True"><Setter TargetName="ComboBd" Property="BorderBrush" Value="#47B5FF"/><Setter TargetName="ComboBd" Property="Background" Value="#0D2134"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
    </Window.Resources>
    <Border CornerRadius="16" Background="#030B14" BorderBrush="#2A658F" BorderThickness="1"><Grid><Grid.RowDefinitions><RowDefinition Height="50"/><RowDefinition Height="*"/></Grid.RowDefinitions>
      <Grid x:Name="TitleBar" Background="#07111B"><TextBlock Text="Импорт маршрутов" Margin="18,0,0,0" VerticalAlignment="Center" Foreground="#F3F7FC" FontWeight="SemiBold" FontSize="14"/><Button x:Name="CloseBtn" Content="×" Width="40" Height="36" HorizontalAlignment="Right" Margin="0,0,8,0" Background="Transparent" BorderThickness="0" Foreground="#DDEAF4" FontSize="21" Cursor="Hand">
                    <Button.Template><ControlTemplate TargetType="Button"><Border x:Name="cb" Background="{TemplateBinding Background}" CornerRadius="8"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="cb" Property="Background" Value="#3A1620"/><Setter Property="Foreground" Value="#FFB8C2"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="cb" Property="Background" Value="#5A1D2A"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>
                </Button></Grid>
      <Grid Grid.Row="1" Margin="24,18,24,22"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="18"/><RowDefinition Height="42"/><RowDefinition Height="32"/><RowDefinition Height="42"/><RowDefinition Height="18"/><RowDefinition Height="Auto"/><RowDefinition Height="18"/><RowDefinition Height="42"/></Grid.RowDefinitions>
        <TextBlock Grid.Row="0" Text="Поддерживается: .bat/.cmd/.txt, route add/delete, Keenetic ip route/no ip route, а также простой список IP/CIDR." TextWrapping="Wrap" Foreground="#B9C9D8" FontSize="13"/>
        <Grid Grid.Row="2"><Grid.ColumnDefinitions><ColumnDefinition Width="175"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="Интерфейс по умолчанию:" Foreground="#EAF2F9" VerticalAlignment="Center"/><ComboBox x:Name="Via" Grid.Column="1" Style="{StaticResource DlgCombo}" IsEditable="True" IsTextSearchEnabled="False"/></Grid>
        <TextBlock Grid.Row="3" Margin="175,4,0,0" Text="Для BAT шлюз 0.0.0.0 заменяется этим интерфейсом." Foreground="#7396B5" FontSize="11.5"/>
        <Grid Grid.Row="4"><Grid.ColumnDefinitions><ColumnDefinition Width="175"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions><TextBlock Text="Описание для импорта:" Foreground="#EAF2F9" VerticalAlignment="Center"/><TextBox x:Name="Comment" Grid.Column="1" Style="{StaticResource DlgText}"/></Grid>
        <StackPanel Grid.Row="6" Margin="175,0,0,0" Orientation="Horizontal"><CheckBox x:Name="Auto" Style="{StaticResource DlgCheck}" Content="auto" IsChecked="True" Margin="0,0,38,0"/><CheckBox x:Name="Reject" Style="{StaticResource DlgCheck}" Content="Эксклюзивный (reject)"/></StackPanel>
        <Grid Grid.Row="8"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="130"/></Grid.ColumnDefinitions><Button x:Name="Cancel" Grid.Column="0" HorizontalAlignment="Right" Width="120" Style="{StaticResource DlgButton}" Content="Отмена"/><Button x:Name="Next" Grid.Column="2" Style="{StaticResource DlgAccent}" Content="Далее"/></Grid>
      </Grid>
    </Grid></Border>
</Window>
'@
    $reader=[System.Xml.XmlNodeReader]::new($impXaml);$dialog=[Windows.Markup.XamlReader]::Load($reader)
    try { if($null -ne $script:WpfRouteManagerWindow -and $script:WpfRouteManagerWindow.IsVisible){$dialog.Owner=$script:WpfRouteManagerWindow;$dialog.WindowStartupLocation='CenterOwner'} } catch {}
    $via=$dialog.FindName('Via');foreach($x in $InterfaceHints){if(-not [string]::IsNullOrWhiteSpace($x)){[void]$via.Items.Add($x)}};$via.Text=$SuggestedInterface
    $comment=$dialog.FindName('Comment');$auto=$dialog.FindName('Auto');$reject=$dialog.FindName('Reject');$title=$dialog.FindName('TitleBar');$close=$dialog.FindName('CloseBtn');$cancel=$dialog.FindName('Cancel');$next=$dialog.FindName('Next');$dialog.Tag=$null
    $title.Add_MouseLeftButtonDown({try{$dialog.DragMove()}catch{}});$close.Add_Click({$dialog.Close()});$cancel.Add_Click({$dialog.Close()})
    $next.Add_Click({$dialog.Tag=[pscustomobject]@{Interface=$via.Text.Trim();Comment=$comment.Text.Trim();Auto=[bool]$auto.IsChecked;Reject=[bool]$reject.IsChecked};$dialog.DialogResult=$true})
    $r=$dialog.ShowDialog();if($r -eq $true){return $dialog.Tag};return $null
}


function Show-RouteImportPreviewDialog {
    param($Owner=$null,[object[]]$Changes,[object[]]$Errors,[string]$FileName)
    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase
    $previewBatchCount=if($Changes.Count -gt 0){[int][Math]::Ceiling($Changes.Count/[double]$RouteImportBatchSize)}else{0}
    $lines=New-Object System.Collections.ArrayList;foreach($c in $Changes){[void]$lines.Add("[$($c.Action.ToUpperInvariant())] $($c.Command)")};if($Errors.Count -gt 0){[void]$lines.Add('');[void]$lines.Add('--- НЕ ИМПОРТИРОВАНО ---');foreach($e in $Errors){[void]$lines.Add("Строка $($e.Line): $($e.Error) | $($e.Text)")}}
    [xml]$pvXaml=@'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation" xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml" Title="Предпросмотр импорта маршрутов" Width="900" Height="650" MinWidth="760" MinHeight="520" WindowStyle="None" AllowsTransparency="True" Background="Transparent" WindowStartupLocation="CenterScreen" FontFamily="Segoe UI">
 <Window.Resources>
  <Style x:Key="B" TargetType="Button"><Setter Property="Height" Value="42"/><Setter Property="MinWidth" Value="120"/><Setter Property="Foreground" Value="#F2F7FC"/><Setter Property="Background" Value="#0B1A2A"/><Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Cursor" Value="Hand"/><Setter Property="Template"><Setter.Value><ControlTemplate TargetType="Button"><Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="1" CornerRadius="10"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#102A43"/><Setter TargetName="b" Property="BorderBrush" Value="#3AA9FF"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Setter.Value></Setter></Style>
  <Style x:Key="BA" TargetType="Button" BasedOn="{StaticResource B}"><Setter Property="Background" Value="#0B3A68"/><Setter Property="BorderBrush" Value="#2CA6FF"/></Style>
 </Window.Resources>
 <Border CornerRadius="16" Background="#030B14" BorderBrush="#2A658F" BorderThickness="1"><Grid><Grid.RowDefinitions><RowDefinition Height="50"/><RowDefinition Height="*"/></Grid.RowDefinitions>
  <Grid x:Name="TitleBar" Background="#07111B"><TextBlock Text="Предпросмотр импорта маршрутов" Margin="18,0,0,0" VerticalAlignment="Center" Foreground="#F3F7FC" FontWeight="SemiBold" FontSize="14"/><Button x:Name="CloseBtn" Content="×" Width="40" Height="36" HorizontalAlignment="Right" Margin="0,0,8,0" Background="Transparent" BorderThickness="0" Foreground="#DDEAF4" FontSize="21" Cursor="Hand">
                    <Button.Template><ControlTemplate TargetType="Button"><Border x:Name="cb" Background="{TemplateBinding Background}" CornerRadius="8"><ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/></Border><ControlTemplate.Triggers><Trigger Property="IsMouseOver" Value="True"><Setter TargetName="cb" Property="Background" Value="#3A1620"/><Setter Property="Foreground" Value="#FFB8C2"/></Trigger><Trigger Property="IsPressed" Value="True"><Setter TargetName="cb" Property="Background" Value="#5A1D2A"/></Trigger></ControlTemplate.Triggers></ControlTemplate></Button.Template>
                </Button></Grid>
  <Grid Grid.Row="1" Margin="22,18,22,20"><Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="14"/><RowDefinition Height="*"/><RowDefinition Height="14"/><RowDefinition Height="42"/></Grid.RowDefinitions>
   <TextBlock x:Name="Summary" Foreground="#B9C9D8" TextWrapping="Wrap"/>
   <TextBox x:Name="Preview" Grid.Row="2" IsReadOnly="True" AcceptsReturn="True" AcceptsTab="True" TextWrapping="NoWrap" VerticalScrollBarVisibility="Auto" HorizontalScrollBarVisibility="Auto" Background="#061321" Foreground="#EAF2F9" BorderBrush="#315C80" BorderThickness="1" Padding="10" FontFamily="Consolas" FontSize="12"/>
   <Grid Grid.Row="4"><Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/><ColumnDefinition Width="130"/></Grid.ColumnDefinitions><Button x:Name="Cancel" Grid.Column="0" HorizontalAlignment="Right" Width="120" Style="{StaticResource B}" Content="Отмена"/><Button x:Name="Apply" Grid.Column="2" Style="{StaticResource BA}" Content="Применить"/></Grid>
  </Grid>
 </Grid></Border>
</Window>
'@
    $reader=[System.Xml.XmlNodeReader]::new($pvXaml);$dialog=[Windows.Markup.XamlReader]::Load($reader);try{if($null -ne $script:WpfRouteManagerWindow -and $script:WpfRouteManagerWindow.IsVisible){$dialog.Owner=$script:WpfRouteManagerWindow;$dialog.WindowStartupLocation='CenterOwner'}}catch{}
    $dialog.FindName('Summary').Text="Файл: $FileName`r`nГотово: $($Changes.Count)   Ошибок/пропусков: $($Errors.Count)   Пакетов: $previewBatchCount (до $RouteImportBatchSize маршрутов)";$dialog.FindName('Preview').Text=@($lines)-join "`r`n"
    $apply=$dialog.FindName('Apply');$apply.IsEnabled=$Changes.Count -gt 0;$cancel=$dialog.FindName('Cancel');$close=$dialog.FindName('CloseBtn');$title=$dialog.FindName('TitleBar')
    $title.Add_MouseLeftButtonDown({try{$dialog.DragMove()}catch{}});$cancel.Add_Click({$dialog.Close()});$close.Add_Click({$dialog.Close()});$apply.Add_Click({$dialog.DialogResult=$true})
    return ($dialog.ShowDialog() -eq $true)
}


function Show-RouteManager {
    if (-not (Test-Path -LiteralPath $CredentialPath)) {
        Show-KeeneticCredentialDialog
        if (-not (Test-Path -LiteralPath $CredentialPath)) { return }
    }

    Add-Type -AssemblyName PresentationFramework
    Add-Type -AssemblyName PresentationCore
    Add-Type -AssemblyName WindowsBase

    [xml]$routeXaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        Title="Keenetic Config Manager — Маршруты" Width="1180" Height="760"
        MinWidth="1020" MinHeight="650" WindowStartupLocation="CenterScreen"
        WindowStyle="None" AllowsTransparency="True" Background="Transparent" FontFamily="Segoe UI" UseLayoutRounding="True" SnapsToDevicePixels="True">
    <Window.Resources>
        <Style x:Key="RouteButton" TargetType="Button">
            <Setter Property="Height" Value="40"/><Setter Property="MinWidth" Value="112"/>
            <Setter Property="Foreground" Value="#F2F7FC"/><Setter Property="Background" Value="#0B1A2A"/>
            <Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontSize" Value="13"/><Setter Property="FontWeight" Value="SemiBold"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Padding" Value="15,0"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="Button">
                    <Border x:Name="b" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="9">
                        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="b" Property="Background" Value="#102A43"/><Setter TargetName="b" Property="BorderBrush" Value="#3AA9FF"/></Trigger>
                        <Trigger Property="IsPressed" Value="True"><Setter TargetName="b" Property="Background" Value="#153B5D"/></Trigger>
                        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="b" Property="Opacity" Value="0.4"/></Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>
        <Style x:Key="RouteAccent" TargetType="Button" BasedOn="{StaticResource RouteButton}"><Setter Property="Background" Value="#0B3A68"/><Setter Property="BorderBrush" Value="#2CA6FF"/></Style>
        <Style x:Key="RouteText" TargetType="TextBox">
            <Setter Property="Height" Value="38"/><Setter Property="Background" Value="#071421"/><Setter Property="Foreground" Value="#F0F6FB"/>
            <Setter Property="CaretBrush" Value="#4FB5FF"/><Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="10,6"/>
        </Style>
        <Style x:Key="RouteCombo" TargetType="ComboBox">
            <Setter Property="Height" Value="38"/>
            <Setter Property="Background" Value="#0B1A2A"/>
            <Setter Property="Foreground" Value="#F0F6FB"/>
            <Setter Property="BorderBrush" Value="#315C80"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="10,4"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="ItemContainerStyle">
                <Setter.Value>
                    <Style TargetType="ComboBoxItem">
                        <Setter Property="Foreground" Value="#F0F6FB"/>
                        <Setter Property="Background" Value="Transparent"/>
                        <Setter Property="Padding" Value="10,7"/>
                        <Setter Property="HorizontalContentAlignment" Value="Stretch"/>
                        <Setter Property="Template">
                            <Setter.Value>
                                <ControlTemplate TargetType="ComboBoxItem">
                                    <Border x:Name="RouteItemBg" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                                        <ContentPresenter VerticalAlignment="Center"/>
                                    </Border>
                                    <ControlTemplate.Triggers>
                                        <Trigger Property="IsHighlighted" Value="True">
                                            <Setter TargetName="RouteItemBg" Property="Background" Value="#153654"/>
                                            <Setter Property="Foreground" Value="#FFFFFF"/>
                                        </Trigger>
                                        <Trigger Property="IsSelected" Value="True">
                                            <Setter TargetName="RouteItemBg" Property="Background" Value="#0E4B79"/>
                                            <Setter Property="Foreground" Value="#FFFFFF"/>
                                        </Trigger>
                                    </ControlTemplate.Triggers>
                                </ControlTemplate>
                            </Setter.Value>
                        </Setter>
                    </Style>
                </Setter.Value>
            </Setter>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="ComboBox">
                        <Grid>
                            <Border x:Name="RouteComboBd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="8"/>
                            <Grid Margin="10,0,8,0">
                                <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="28"/></Grid.ColumnDefinitions>
                                <ContentPresenter VerticalAlignment="Center" TextElement.Foreground="{TemplateBinding Foreground}" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}"/>
                                <TextBlock Grid.Column="1" Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" Foreground="#9FC9EC" HorizontalAlignment="Center" VerticalAlignment="Center" FontSize="11"/>
                            </Grid>
                            <ToggleButton Background="Transparent" BorderThickness="0" Focusable="False" IsChecked="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}">
                                <ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border Background="Transparent"/></ControlTemplate></ToggleButton.Template>
                            </ToggleButton>
                            <Popup x:Name="RoutePopup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                                <Border Background="#091827" BorderBrush="#2D638F" BorderThickness="1" CornerRadius="8" Margin="0,4,0,0" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                                    <ScrollViewer Margin="4" SnapsToDevicePixels="True" MaxHeight="300"><StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
                                </Border>
                            </Popup>
                        </Grid>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="RouteComboBd" Property="BorderBrush" Value="#3CA9FF"/><Setter TargetName="RouteComboBd" Property="Background" Value="#0D2134"/></Trigger>
                            <Trigger Property="IsDropDownOpen" Value="True"><Setter TargetName="RouteComboBd" Property="BorderBrush" Value="#47B5FF"/><Setter TargetName="RouteComboBd" Property="Background" Value="#0D2134"/></Trigger>
                            <Trigger Property="IsEnabled" Value="False"><Setter TargetName="RouteComboBd" Property="Opacity" Value="0.5"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <ControlTemplate x:Key="KcmScrollPageButtonTemplate" TargetType="{x:Type RepeatButton}">
            <Border Background="Transparent"/>
        </ControlTemplate>
        <Style x:Key="KcmVerticalScrollThumb" TargetType="{x:Type Thumb}">
            <Setter Property="Height" Value="104"/>
            <Setter Property="MinHeight" Value="104"/>
            <Setter Property="MinWidth" Value="20"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Thumb}">
                        <Border x:Name="ThumbBg" Background="#35698E" CornerRadius="8" Margin="2,0" MinHeight="104" MinWidth="18">
                            <Border.Effect><DropShadowEffect Color="#007ACC" BlurRadius="5" ShadowDepth="0" Opacity="0.14"/></Border.Effect>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ThumbBg" Property="Background" Value="#3C789F"/></Trigger>
                            <Trigger Property="IsDragging" Value="True"><Setter TargetName="ThumbBg" Property="Background" Value="#49A8E8"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="KcmHorizontalScrollThumb" TargetType="{x:Type Thumb}">
            <Setter Property="MinWidth" Value="44"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Thumb}">
                        <Border x:Name="ThumbBg" Background="#2A526F" CornerRadius="7" Margin="1,3">
                            <Border.Effect><DropShadowEffect Color="#007ACC" BlurRadius="5" ShadowDepth="0" Opacity="0.14"/></Border.Effect>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ThumbBg" Property="Background" Value="#3C789F"/></Trigger>
                            <Trigger Property="IsDragging" Value="True"><Setter TargetName="ThumbBg" Property="Background" Value="#49A8E8"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <ControlTemplate x:Key="KcmVerticalScrollBarTemplate" TargetType="{x:Type ScrollBar}">
            <Border Background="#071521" CornerRadius="9" Padding="0">
                <Track x:Name="PART_Track" IsDirectionReversed="True" Focusable="False" Orientation="Vertical" Margin="0">
                    <Track.DecreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageUpCommand}" Template="{StaticResource KcmScrollPageButtonTemplate}" Focusable="False"/></Track.DecreaseRepeatButton>
                    <Track.Thumb><Thumb Style="{StaticResource KcmVerticalScrollThumb}"/></Track.Thumb>
                    <Track.IncreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageDownCommand}" Template="{StaticResource KcmScrollPageButtonTemplate}" Focusable="False"/></Track.IncreaseRepeatButton>
                </Track>
            </Border>
        </ControlTemplate>
        <ControlTemplate x:Key="KcmHorizontalScrollBarTemplate" TargetType="{x:Type ScrollBar}">
            <Grid Background="#061321">
                <Track x:Name="PART_Track" IsDirectionReversed="False" Focusable="False" Orientation="Horizontal" ViewportSize="{TemplateBinding ViewportSize}">
                    <Track.DecreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageLeftCommand}" Template="{StaticResource KcmScrollPageButtonTemplate}" Focusable="False"/></Track.DecreaseRepeatButton>
                    <Track.Thumb><Thumb Style="{StaticResource KcmHorizontalScrollThumb}"/></Track.Thumb>
                    <Track.IncreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageRightCommand}" Template="{StaticResource KcmScrollPageButtonTemplate}" Focusable="False"/></Track.IncreaseRepeatButton>
                </Track>
            </Grid>
        </ControlTemplate>
        <Style x:Key="KcmRouteScrollBarStyle" TargetType="{x:Type ScrollBar}">
            <Setter Property="Background" Value="#071521"/>
            <Setter Property="Width" Value="28"/>
            <Setter Property="MinWidth" Value="28"/>
            <Setter Property="Margin" Value="0"/>
            <Setter Property="Template" Value="{StaticResource KcmVerticalScrollBarTemplate}"/>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="MinWidth" Value="0"/>
                    <Setter Property="Height" Value="18"/>
                    <Setter Property="Template" Value="{StaticResource KcmHorizontalScrollBarTemplate}"/>
                </Trigger>
            </Style.Triggers>
        </Style>
        <Style TargetType="{x:Type ScrollBar}" BasedOn="{StaticResource KcmRouteScrollBarStyle}"/>
        <!-- Dedicated external route scrollbar. This is intentionally NOT the DataGrid internal scrollbar. -->
        <Style x:Key="RouteExternalThumbStyle" TargetType="{x:Type Thumb}">
            <Setter Property="Height" Value="76"/>
            <Setter Property="MinHeight" Value="76"/>
            <Setter Property="MinWidth" Value="18"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Thumb}">
                        <Border x:Name="ExternalThumbBg" Background="#326B92" CornerRadius="9" Margin="3,0" MinHeight="76" MinWidth="16">
                            <Border.Effect><DropShadowEffect Color="#007ACC" BlurRadius="7" ShadowDepth="0" Opacity="0.18"/></Border.Effect>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ExternalThumbBg" Property="Background" Value="#4386B1"/></Trigger>
                            <Trigger Property="IsDragging" Value="True"><Setter TargetName="ExternalThumbBg" Property="Background" Value="#52B5F5"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="RouteExternalScrollBarStyle" TargetType="{x:Type ScrollBar}">
            <Setter Property="Width" Value="28"/>
            <Setter Property="MinWidth" Value="28"/>
            <Setter Property="Background" Value="#071521"/>
            <Setter Property="Margin" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ScrollBar}">
                        <Border Background="#071521" BorderBrush="#183B56" BorderThickness="1,0,0,0" CornerRadius="0,7,7,0">
                            <Track x:Name="PART_Track" Orientation="Vertical" IsDirectionReversed="True" Focusable="False" Margin="0" ViewportSize="NaN">
                                <Track.DecreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageUpCommand}" Template="{StaticResource KcmScrollPageButtonTemplate}" Focusable="False"/></Track.DecreaseRepeatButton>
                                <Track.Thumb><Thumb Style="{StaticResource RouteExternalThumbStyle}"/></Track.Thumb>
                                <Track.IncreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageDownCommand}" Template="{StaticResource KcmScrollPageButtonTemplate}" Focusable="False"/></Track.IncreaseRepeatButton>
                            </Track>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style TargetType="DataGrid">
            <Setter Property="Background" Value="#04101B"/><Setter Property="Foreground" Value="#EAF2F9"/>
            <Setter Property="BorderBrush" Value="#234A68"/><Setter Property="BorderThickness" Value="1"/>
            <Setter Property="RowBackground" Value="#071421"/><Setter Property="AlternatingRowBackground" Value="#091927"/>
            <Setter Property="HorizontalGridLinesBrush" Value="#17344E"/><Setter Property="VerticalGridLinesBrush" Value="#17344E"/>
            <Setter Property="HeadersVisibility" Value="Column"/><Setter Property="GridLinesVisibility" Value="All"/>
            <Setter Property="RowHeight" Value="28"/><Setter Property="ColumnHeaderHeight" Value="34"/>
            <Setter Property="SelectionMode" Value="Extended"/><Setter Property="SelectionUnit" Value="FullRow"/>
        </Style>
        <Style TargetType="DataGridColumnHeader">
            <Setter Property="Background" Value="#0B1D2D"/><Setter Property="Foreground" Value="#EDF5FC"/><Setter Property="BorderBrush" Value="#234A68"/><Setter Property="BorderThickness" Value="0,0,1,1"/><Setter Property="Padding" Value="8,0"/><Setter Property="FontWeight" Value="SemiBold"/>
        </Style>
        <Style TargetType="DataGridCell">
            <Setter Property="Foreground" Value="#EAF2F9"/><Setter Property="BorderBrush" Value="#17344E"/><Setter Property="Padding" Value="5,0"/>
            <Style.Triggers><Trigger Property="IsSelected" Value="True"><Setter Property="Background" Value="#0E5A93"/><Setter Property="Foreground" Value="White"/></Trigger></Style.Triggers>
        </Style>
    </Window.Resources>
    <Border CornerRadius="16" Background="#030B14" BorderBrush="#3576A4" BorderThickness="1" SnapsToDevicePixels="True">
        <Border.Effect><DropShadowEffect Color="#007ACC" BlurRadius="24" ShadowDepth="0" Opacity="0.24"/></Border.Effect>
        <Grid>
            <Grid.RowDefinitions><RowDefinition Height="52"/><RowDefinition Height="*"/></Grid.RowDefinitions>
            <Border x:Name="RouteTitleBar" Background="#07111B" CornerRadius="15,15,0,0">
                <Grid>
                    <StackPanel Orientation="Horizontal" Margin="14,0,0,0" VerticalAlignment="Center">
                        <TextBlock Text="Keenetic Config Manager — Маршруты" VerticalAlignment="Center" Foreground="#F3F7FC" FontWeight="SemiBold" FontSize="15"/>
                    </StackPanel>
                    <Button x:Name="RouteCloseTitle" Content="×" Width="48" Height="42" HorizontalAlignment="Right" Margin="0,0,6,0"
                            Background="Transparent" BorderThickness="0" Foreground="#DDEAF4" FontSize="21" Cursor="Hand" Focusable="False">
                        <Button.Template>
                            <ControlTemplate TargetType="Button">
                                <Border x:Name="cb" Width="42" Height="34" HorizontalAlignment="Center" VerticalAlignment="Center"
                                        Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="8">
                                    <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                                </Border>
                                <ControlTemplate.Triggers>
                                    <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="cb" Property="Background" Value="#2A1118"/><Setter TargetName="cb" Property="BorderBrush" Value="#6F2B3A"/><Setter Property="Foreground" Value="#FF9EAA"/></Trigger>
                                    <Trigger Property="IsPressed" Value="True"><Setter TargetName="cb" Property="Background" Value="#431821"/><Setter TargetName="cb" Property="BorderBrush" Value="#A33D50"/></Trigger>
                                </ControlTemplate.Triggers>
                            </ControlTemplate>
                        </Button.Template>
                    </Button>
                </Grid>
            </Border>
            <Grid Grid.Row="1" Margin="20,16,20,18">
                <Grid.RowDefinitions><RowDefinition Height="Auto"/><RowDefinition Height="14"/><RowDefinition Height="42"/><RowDefinition Height="14"/><RowDefinition Height="*"/><RowDefinition Height="10"/><RowDefinition Height="28"/><RowDefinition Height="10"/><RowDefinition Height="42"/></Grid.RowDefinitions>
                <StackPanel Grid.Row="0"><TextBlock Text="Статические маршруты" Foreground="#F5F8FC" FontSize="22" FontWeight="Bold"/><TextBlock Text="Добавление, удаление и массовый импорт BAT/CMD/TXT. Перед изменениями создаётся полный startup/running backup." Foreground="#7894AC" Margin="0,5,0,0"/></StackPanel>
                <Grid Grid.Row="2"><Grid.ColumnDefinitions><ColumnDefinition Width="90"/><ColumnDefinition Width="220"/><ColumnDefinition Width="18"/><ColumnDefinition Width="58"/><ColumnDefinition Width="250"/><ColumnDefinition Width="*"/><ColumnDefinition Width="116"/><ColumnDefinition Width="10"/><ColumnDefinition Width="116"/><ColumnDefinition Width="10"/><ColumnDefinition Width="125"/></Grid.ColumnDefinitions>
                    <TextBlock Text="Интерфейс:" VerticalAlignment="Center" Foreground="#EAF2F9"/><ComboBox x:Name="RouteFilter" Grid.Column="1" Style="{StaticResource RouteCombo}"/>
                    <TextBlock Grid.Column="3" Text="Поиск:" VerticalAlignment="Center" Foreground="#EAF2F9"/><TextBox x:Name="RouteSearch" Grid.Column="4" Style="{StaticResource RouteText}"/>
                    <Button x:Name="RouteRefresh" Grid.Column="6" Style="{StaticResource RouteButton}" Content="Обновить"/><Button x:Name="RouteAdd" Grid.Column="8" Style="{StaticResource RouteButton}" Content="Добавить"/><Button x:Name="RouteImport" Grid.Column="10" Style="{StaticResource RouteButton}" Content="Импорт"/>
                </Grid>
                <Grid Grid.Row="4">
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="28"/></Grid.ColumnDefinitions>
                    <DataGrid x:Name="RouteGrid" Grid.Column="0" AutoGenerateColumns="False" IsReadOnly="True" CanUserAddRows="False" CanUserDeleteRows="False" AlternationCount="2"
                              EnableRowVirtualization="True" EnableColumnVirtualization="True" ScrollViewer.CanContentScroll="True"
                              ScrollViewer.VerticalScrollBarVisibility="Hidden" ScrollViewer.HorizontalScrollBarVisibility="Auto">
                        <DataGrid.Columns>
                            <DataGridTextColumn Header="Вкл." Binding="{Binding State}" Width="55"/>
                            <DataGridTextColumn Header="Тип" Binding="{Binding Family}" Width="55"/>
                            <DataGridTextColumn Header="Назначение" Binding="{Binding Destination}" Width="155"/>
                            <DataGridTextColumn Header="Интерфейс / шлюз" Binding="{Binding Via}" Width="180"/>
                            <DataGridTextColumn Header="Auto" Binding="{Binding AutoText}" Width="52"/>
                            <DataGridTextColumn Header="Экскл." Binding="{Binding RejectText}" Width="58"/>
                            <DataGridTextColumn Header="Описание" Binding="{Binding Comment}" Width="160"/>
                            <DataGridTextColumn Header="Команда Keenetic" Binding="{Binding RawLine}" Width="*"/>
                        </DataGrid.Columns>
                    </DataGrid>
                    <ScrollBar x:Name="RouteExternalScroll" Grid.Column="1" Orientation="Vertical" Style="{StaticResource RouteExternalScrollBarStyle}"
                               Minimum="0" Maximum="0" Value="0" SmallChange="1" LargeChange="10"/>
                    <Border x:Name="RouteLoadingOverlay" Grid.ColumnSpan="2" Background="#E608111B" BorderBrush="#234A68" BorderThickness="1" Visibility="Visible">
                        <Border Width="360" Padding="24,20" CornerRadius="14" Background="#0A1B2B" BorderBrush="#315C80" BorderThickness="1" HorizontalAlignment="Center" VerticalAlignment="Center">
                            <StackPanel>
                                <TextBlock Text="Загрузка маршрутов…" Foreground="#F4F8FC" FontSize="17" FontWeight="SemiBold" HorizontalAlignment="Center"/>
                                <TextBlock Text="Читаем running-config Keenetic" Foreground="#7FA1BD" FontSize="12" Margin="0,7,0,14" HorizontalAlignment="Center"/>
                                <ProgressBar IsIndeterminate="True" Height="4" Background="#10253A" Foreground="#2CA6FF" BorderThickness="0"/>
                            </StackPanel>
                        </Border>
                    </Border>
                </Grid>
                <TextBlock x:Name="RouteStatus" Grid.Row="6" Foreground="#7894AC" VerticalAlignment="Center"/>
                <Grid Grid.Row="8"><Grid.ColumnDefinitions><ColumnDefinition Width="180"/><ColumnDefinition Width="12"/><ColumnDefinition Width="150"/><ColumnDefinition Width="12"/><ColumnDefinition Width="170"/><ColumnDefinition Width="*"/><ColumnDefinition Width="125"/></Grid.ColumnDefinitions>
                    <Button x:Name="RouteDelete" Grid.Column="0" Style="{StaticResource RouteButton}" Content="Удалить выбранные"/>
                    <Button x:Name="RouteExport" Grid.Column="2" Style="{StaticResource RouteButton}" Content="Экспорт BAT"/>
                    <Button x:Name="RouteBackups" Grid.Column="4" Style="{StaticResource RouteButton}" Content="Бэкапы маршрутов"/>
                    <Button x:Name="RouteClose" Grid.Column="6" Style="{StaticResource RouteButton}" Content="Закрыть"/>
                </Grid>
            </Grid>
        </Grid>
    </Border>
</Window>
'@

    $routeReader = [System.Xml.XmlNodeReader]::new($routeXaml)
    $dialog = [Windows.Markup.XamlReader]::Load($routeReader)
    $script:WpfRouteManagerWindow = $dialog
    try { if ($null -ne $script:WpfMainWindow -and $script:WpfMainWindow.IsVisible) { $dialog.Owner=$script:WpfMainWindow; $dialog.WindowStartupLocation='CenterOwner' } } catch {}

    # Use the same application icon as the main WPF window. Without this, Windows
    # falls back to the host process icon (powershell.exe) for the Routes window.
    try {
        $routeIcoPath = Join-Path (Split-Path -Parent $PSCommandPath) 'Keenetic-Config-Manager.ico'
        if (Test-Path -LiteralPath $routeIcoPath) {
            $dialog.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]$routeIcoPath)
        }
        elseif ($null -ne $script:WpfMainWindow -and $null -ne $script:WpfMainWindow.Icon) {
            $dialog.Icon = $script:WpfMainWindow.Icon
        }
    } catch {}

    $filter=$dialog.FindName('RouteFilter'); $search=$dialog.FindName('RouteSearch'); $grid=$dialog.FindName('RouteGrid'); $routeExternalScroll=$dialog.FindName('RouteExternalScroll'); $status=$dialog.FindName('RouteStatus'); $loadingOverlay=$dialog.FindName('RouteLoadingOverlay')
    $refresh=$dialog.FindName('RouteRefresh'); $add=$dialog.FindName('RouteAdd'); $import=$dialog.FindName('RouteImport'); $delete=$dialog.FindName('RouteDelete'); $export=$dialog.FindName('RouteExport'); $backups=$dialog.FindName('RouteBackups'); $close=$dialog.FindName('RouteClose')
    $titleBar=$dialog.FindName('RouteTitleBar'); $titleClose=$dialog.FindName('RouteCloseTitle')

    # Route table uses its own EXTERNAL scrollbar. The DataGrid internal vertical bar is hidden.
    # This avoids WPF DataGrid's theme geometry (header offset + microscopic proportional thumb).
    $routeScrollState = @{
        Viewer = $null
        Syncing = $false
        Hooked = $false
    }

    $findRouteGridScrollViewer = {
        try {
            if ($null -ne $routeScrollState.Viewer) { return $routeScrollState.Viewer }
            $grid.ApplyTemplate() | Out-Null
            $grid.UpdateLayout()
            $queue = [System.Collections.Queue]::new()
            $queue.Enqueue($grid)
            while ($queue.Count -gt 0) {
                $node = $queue.Dequeue()
                $count = [System.Windows.Media.VisualTreeHelper]::GetChildrenCount($node)
                for ($i=0; $i -lt $count; $i++) {
                    $child = [System.Windows.Media.VisualTreeHelper]::GetChild($node,$i)
                    if ($child -is [System.Windows.Controls.ScrollViewer]) {
                        # DataGrid's main ScrollViewer is normally named DG_ScrollViewer.
                        if ($child.Name -eq 'DG_ScrollViewer' -or $null -eq $routeScrollState.Viewer) {
                            $routeScrollState.Viewer = $child
                            if ($child.Name -eq 'DG_ScrollViewer') { return $child }
                        }
                    }
                    $queue.Enqueue($child)
                }
            }
            return $routeScrollState.Viewer
        } catch { return $null }
    }

    $syncExternalRouteScroll = {
        try {
            $sv = & $findRouteGridScrollViewer
            if ($null -eq $sv -or $null -eq $routeExternalScroll) { return }
            $routeScrollState.Syncing = $true
            $max = [Math]::Max(0.0, [double]$sv.ScrollableHeight)
            $routeExternalScroll.Minimum = 0
            $routeExternalScroll.Maximum = $max
            $routeExternalScroll.LargeChange = [Math]::Max(1.0, [double]$sv.ViewportHeight)
            $routeExternalScroll.SmallChange = 1
            $value = [Math]::Min($max, [Math]::Max(0.0, [double]$sv.VerticalOffset))
            $routeExternalScroll.Value = $value
            $routeExternalScroll.IsEnabled = ($max -gt 0)
            $routeScrollState.Syncing = $false
        } catch { $routeScrollState.Syncing = $false }
    }

    $hookRouteScrollViewer = {
        try {
            $sv = & $findRouteGridScrollViewer
            if ($null -eq $sv) { return }
            if (-not $routeScrollState.Hooked) {
                $sv.Add_ScrollChanged({
                    if (-not $routeScrollState.Syncing) { & $syncExternalRouteScroll }
                })
                $routeScrollState.Hooked = $true
            }
            & $syncExternalRouteScroll
        } catch {}
    }

    if ($null -ne $routeExternalScroll) {
        $routeExternalScroll.Add_ValueChanged({
            try {
                if ($routeScrollState.Syncing) { return }
                $sv = & $findRouteGridScrollViewer
                if ($null -eq $sv) { return }
                $routeScrollState.Syncing = $true
                $sv.ScrollToVerticalOffset([double]$routeExternalScroll.Value)
                $routeScrollState.Syncing = $false
            } catch { $routeScrollState.Syncing = $false }
        })
    }

    $grid.Add_Loaded({
        $grid.Dispatcher.BeginInvoke([System.Action]{ & $hookRouteScrollViewer }, [System.Windows.Threading.DispatcherPriority]::Loaded) | Out-Null
    })

    $script:RouteManagerRoutes=@()

    $applyFilter = {
        $selectedInterface=[string]$filter.SelectedItem; $query=$search.Text.Trim()
        $items=@($script:RouteManagerRoutes | Where-Object {
            ($selectedInterface -eq 'Все интерфейсы' -or [string]::IsNullOrWhiteSpace($selectedInterface) -or $_.Via -eq $selectedInterface) -and
            ([string]::IsNullOrWhiteSpace($query) -or $_.RawLine.IndexOf($query,[StringComparison]::OrdinalIgnoreCase) -ge 0)
        })
        $view=@(foreach($route in $items){ [pscustomobject]@{ State=$(if($route.Disabled){'Нет'}else{'Да'}); Family=$route.Family; Destination=$route.Destination; Via=$route.Via; AutoText=$(if($route.Auto){'✓'}else{''}); RejectText=$(if($route.Reject){'✓'}else{''}); Comment=$route.Comment; RawLine=$route.RawLine; Original=$route } })
        $grid.ItemsSource=$null; $grid.ItemsSource=[object[]]$view
        $grid.Dispatcher.BeginInvoke([System.Action]{ & $hookRouteScrollViewer }, [System.Windows.Threading.DispatcherPriority]::Loaded) | Out-Null
        $status.Text=("Показано: {0} из {1}" -f $items.Count,$script:RouteManagerRoutes.Count)
    }

    $routeWorkerResultPath = Join-Path $DataDir ("route-worker-{0}-{1}.xml" -f $PID,([guid]::NewGuid().ToString('N')))
    $routeLoaderState = [pscustomobject]@{ Process = $null; ResultPath = $routeWorkerResultPath }
    $routeLoadTimer = [System.Windows.Threading.DispatcherTimer]::new()
    $routeLoadTimer.Interval = [TimeSpan]::FromMilliseconds(200)

    $setRouteLoading = {
        param([bool]$Loading,[string]$Message='')
        if ($Loading) {
            $loadingOverlay.Visibility = [System.Windows.Visibility]::Visible
            $grid.IsEnabled = $false
            $refresh.IsEnabled = $false; $add.IsEnabled = $false; $import.IsEnabled = $false
            $delete.IsEnabled = $false; $export.IsEnabled = $false
            $backups.IsEnabled = $false; $close.IsEnabled = $false
            if ([string]::IsNullOrWhiteSpace($Message)) { $Message='Загрузка маршрутов…' }
            $status.Text = $Message
        }
        else {
            $loadingOverlay.Visibility = [System.Windows.Visibility]::Collapsed
            $grid.IsEnabled = $true
            $refresh.IsEnabled = $true; $add.IsEnabled = $true; $import.IsEnabled = $true
            $delete.IsEnabled = $true; $export.IsEnabled = $true
            $backups.IsEnabled = $true; $close.IsEnabled = $true
        }
    }

    $stopRouteWorker = {
        try {
            if ($null -ne $routeLoaderState.Process) {
                try { if (-not $routeLoaderState.Process.HasExited) { Stop-Process -Id $routeLoaderState.Process.Id -Force -ErrorAction SilentlyContinue } } catch {}
                try { $routeLoaderState.Process.Dispose() } catch {}
            }
        } catch {}
        $routeLoaderState.Process = $null
        try { Remove-Item -LiteralPath $routeWorkerResultPath -Force -ErrorAction SilentlyContinue } catch {}
    }

    $completeRouteLoad = {
        param($Payload)
        if ($null -eq $Payload) { throw 'Фоновый загрузчик маршрутов вернул пустой результат.' }
        if (-not [bool]$Payload.Ok) { throw ([string]$Payload.Error) }
        $script:RouteManagerRoutes = @($Payload.Routes)
        $current=[string]$filter.SelectedItem; $filter.Items.Clear(); [void]$filter.Items.Add('Все интерфейсы')
        $vias=@($script:RouteManagerRoutes | ForEach-Object {$_.Via} | Where-Object {$_} | Sort-Object -Unique); foreach($viaName in $vias){[void]$filter.Items.Add([string]$viaName)}
        if(-not [string]::IsNullOrWhiteSpace($current) -and $filter.Items.Contains($current)){ $filter.SelectedItem=$current }
        else { $suggested=[string]$wireGuardInterfaceCombo.SelectedItem; if(-not [string]::IsNullOrWhiteSpace($suggested) -and $filter.Items.Contains($suggested)){ $filter.SelectedItem=$suggested } else {$filter.SelectedIndex=0} }
        & $applyFilter
        & $setRouteLoading $false
    }

    $routeLoadTimer.Add_Tick({
        try {
            if (Test-Path -LiteralPath $routeWorkerResultPath) {
                $payload = Import-Clixml -LiteralPath $routeWorkerResultPath -ErrorAction Stop
                $routeLoadTimer.Stop()
                try { if ($null -ne $routeLoaderState.Process) { $routeLoaderState.Process.WaitForExit(100) | Out-Null; $routeLoaderState.Process.Dispose() } } catch {}
                $routeLoaderState.Process = $null
                try { Remove-Item -LiteralPath $routeWorkerResultPath -Force -ErrorAction SilentlyContinue } catch {}
                try { & $completeRouteLoad $payload }
                catch {
                    & $setRouteLoading $false
                    $status.Text=("Ошибка: {0}" -f $_.Exception.Message)
                    [System.Windows.MessageBox]::Show($status.Text,$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error)|Out-Null
                }
                return
            }
            if ($null -ne $routeLoaderState.Process -and $routeLoaderState.Process.HasExited) {
                $routeLoadTimer.Stop()
                $exitCode = $routeLoaderState.Process.ExitCode
                try { $routeLoaderState.Process.Dispose() } catch {}
                $routeLoaderState.Process = $null
                & $setRouteLoading $false
                $status.Text = "Ошибка фоновой загрузки маршрутов (код $exitCode)."
                [System.Windows.MessageBox]::Show($status.Text,$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error)|Out-Null
            }
        } catch {
            $routeLoadTimer.Stop()
            & $setRouteLoading $false
            $status.Text=("Ошибка: {0}" -f $_.Exception.Message)
        }
    })

    $refreshGrid = {
        try {
            if ($null -ne $routeLoaderState.Process -and -not $routeLoaderState.Process.HasExited) { return }
            try { Remove-Item -LiteralPath $routeWorkerResultPath -Force -ErrorAction SilentlyContinue } catch {}
            & $setRouteLoading $true 'Загрузка маршрутов…'
            $args = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -RouteWorker -RouteWorkerOutputPath `"$routeWorkerResultPath`" -ParentPid $PID"
            $routeLoaderState.Process = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $args -WindowStyle Hidden -PassThru
            $routeLoadTimer.Start()
        }
        catch {
            & $setRouteLoading $false
            $status.Text=("Ошибка: {0}" -f $_.Exception.Message)
            [System.Windows.MessageBox]::Show($status.Text,$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error)|Out-Null
        }
    }

    $titleBar.Add_MouseLeftButtonDown({ try{$dialog.DragMove()}catch{} }); $titleClose.Add_Click({$dialog.Close()}); $close.Add_Click({$dialog.Close()})
    $refresh.Add_Click({ & $refreshGrid }); $filter.Add_SelectionChanged({ & $applyFilter }); $search.Add_TextChanged({ & $applyFilter })

    $add.Add_Click({
        try {
            $hints=@(@($script:RouteManagerRoutes | ForEach-Object {$_.Via} | Where-Object {$_}) + @(Get-WireGuardInterfaceNames) | Sort-Object -Unique)
            $change=Show-RouteAddDialog -Owner $null -InterfaceHints $hints; if($null -eq $change){return}
            if([System.Windows.MessageBox]::Show(("Добавить маршрут?`r`n`r`n{0}" -f $change.Command),$AppName,[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Question) -ne [System.Windows.MessageBoxResult]::Yes){return}
            $script:Busy=$true; try{$result=Invoke-KeeneticRouteChangesSafely -Changes @($change) -OperationName 'add'}finally{$script:Busy=$false}
            [System.Windows.MessageBox]::Show(("Маршрут добавлен.`r`nBackup: {0}" -f $result.BackupFolder),$AppName)|Out-Null; & $refreshGrid
        } catch {[System.Windows.MessageBox]::Show($_.Exception.Message,$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error)|Out-Null}
    })

    $delete.Add_Click({
        try {
            $selected=@($grid.SelectedItems); if($selected.Count -eq 0){[System.Windows.MessageBox]::Show('Выберите один или несколько маршрутов.',$AppName)|Out-Null;return}
            $changes=New-Object System.Collections.ArrayList
            foreach($view in $selected){$route=$view.Original;if($null -eq $route){continue};$inverse=New-Object System.Collections.ArrayList;[void]$inverse.Add($route.RawLine);if($route.Disabled){$familyCommand='ip';if($route.Family -eq 'IPv6'){$familyCommand='ipv6'};[void]$inverse.Add("$familyCommand route disable")};[void]$changes.Add([pscustomobject]@{Action='delete';Command=$route.DeleteCommand;ExpectedLine=$route.RawLine;InverseCommands=@($inverse);Description='удаление статического маршрута'})}
            if([System.Windows.MessageBox]::Show(("Удалить выбранные маршруты: {0}?`r`nПеред удалением будет сохранён полный startup/running backup." -f $changes.Count),$AppName,[System.Windows.MessageBoxButton]::YesNo,[System.Windows.MessageBoxImage]::Warning) -ne [System.Windows.MessageBoxResult]::Yes){return}
            $script:Busy=$true;try{$result=Invoke-KeeneticRouteChangesSafely -Changes @($changes) -OperationName 'delete-selected'}finally{$script:Busy=$false}
            [System.Windows.MessageBox]::Show(("Удалено: {0}.`r`nBackup: {1}" -f $result.Count,$result.BackupFolder),$AppName)|Out-Null;& $refreshGrid
        } catch {[System.Windows.MessageBox]::Show($_.Exception.Message,$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error)|Out-Null}
    })

    $import.Add_Click({
        try {
            $fileDialog=[System.Windows.Forms.OpenFileDialog]::new();$fileDialog.Title='Выберите BAT/CMD/TXT со списком маршрутов';$fileDialog.Filter='Маршруты (*.bat;*.cmd;*.txt;*.list)|*.bat;*.cmd;*.txt;*.list|Все файлы (*.*)|*.*';if($fileDialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK){return}
            $hints=@(@($script:RouteManagerRoutes | ForEach-Object {$_.Via} | Where-Object {$_}) + @(Get-WireGuardInterfaceNames) | Sort-Object -Unique);$suggested=[string]$filter.SelectedItem;if($suggested -eq 'Все интерфейсы'){$suggested=[string]$wireGuardInterfaceCombo.SelectedItem}
            $options=Show-RouteImportOptionsDialog -Owner $null -InterfaceHints $hints -SuggestedInterface $suggested;if($null -eq $options){return}
            $changes=New-Object System.Collections.ArrayList;$errors=New-Object System.Collections.ArrayList;$lineNumber=0
            foreach($line in [IO.File]::ReadAllLines($fileDialog.FileName)){$lineNumber++;try{$change=Convert-KeeneticRouteImportLineToChange -Line $line -DefaultInterface $options.Interface -Auto:$options.Auto -Reject:$options.Reject -Comment $options.Comment -CurrentRoutes $script:RouteManagerRoutes;if($null -ne $change){$change|Add-Member -NotePropertyName SourceLine -NotePropertyValue $line -Force;[void]$changes.Add($change)}}catch{[void]$errors.Add([pscustomobject]@{Line=$lineNumber;Text=$line;Error=$_.Exception.Message})}}
            if(-not (Show-RouteImportPreviewDialog -Owner $null -Changes @($changes) -Errors @($errors) -FileName ([IO.Path]::GetFileName($fileDialog.FileName)))){return}
            $script:Busy=$true;try{$result=Invoke-KeeneticRouteImportInBatchesSafely -Changes @($changes) -Owner $null -SourceFileName ([IO.Path]::GetFileName($fileDialog.FileName))}finally{$script:Busy=$false}
            [System.Windows.MessageBox]::Show(("Импорт завершён.`r`nДобавлено: {0}.`r`nПовторных маршрутов: {1}.`r`nПакетов: {2} по максимум {3}.`r`nBackup: {4}" -f $result.Count,$result.DuplicateCount,$result.BatchCount,$result.BatchSize,$result.BackupFolder),$AppName)|Out-Null;& $refreshGrid
        } catch {[System.Windows.MessageBox]::Show($_.Exception.Message,$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error)|Out-Null}
    })

    $export.Add_Click({
        try {
            $selected=@($grid.SelectedItems);$items=New-Object System.Collections.ArrayList
            if($selected.Count -gt 0){foreach($v in $selected){if($null -ne $v.Original){[void]$items.Add($v.Original)}}}else{foreach($v in @($grid.ItemsSource)){if($null -ne $v.Original){[void]$items.Add($v.Original)}}}
            if($items.Count -eq 0){return};$saveDialog=[System.Windows.Forms.SaveFileDialog]::new();$saveDialog.Title='Экспорт маршрутов в BAT';$saveDialog.Filter='BAT (*.bat)|*.bat|Text (*.txt)|*.txt';$saveDialog.FileName='keenetic-routes.bat';if($saveDialog.ShowDialog() -ne [System.Windows.Forms.DialogResult]::OK){return}
            $output=New-Object System.Collections.ArrayList;[void]$output.Add('@echo off');[void]$output.Add('rem Exported by Keenetic Config Manager')
            foreach($route in $items){if($route.Family -ne 'IPv4'){[void]$output.Add("rem IPv6: $($route.RawLine)");continue};if(-not [string]::IsNullOrWhiteSpace($route.Comment)){[void]$output.Add("rem $($route.Comment)")};$destination=$route.Destination;$mask='255.255.255.255';$ip=$destination;if($destination -match '^(?<ip>[^/]+)/(?<prefix>\d+)$'){$ip=$Matches.ip;$prefix=[int]$Matches.prefix;$bits=('1'*$prefix).PadRight(32,'0');$octets=@();for($i=0;$i -lt 32;$i+=8){$octets += [Convert]::ToInt32($bits.Substring($i,8),2)};$mask=$octets -join '.'}elseif($destination -eq 'default'){$ip='0.0.0.0';$mask='0.0.0.0'};[void]$output.Add("route add $ip mask $mask 0.0.0.0")}
            [IO.File]::WriteAllLines($saveDialog.FileName,@($output),[Text.Encoding]::ASCII);[System.Windows.MessageBox]::Show(("Экспортировано: {0}" -f $items.Count),$AppName)|Out-Null
        } catch {[System.Windows.MessageBox]::Show($_.Exception.Message,$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error)|Out-Null}
    })
    $backups.Add_Click({if(-not(Test-Path -LiteralPath $RouteBackupDir)){New-Item -ItemType Directory -Path $RouteBackupDir -Force|Out-Null};Start-Process explorer.exe -ArgumentList ('"{0}"' -f $RouteBackupDir)})

    $script:RouteManagerActive = $true
    try { Stop-KcmStatusWorker } catch {}
    $dialog.Add_ContentRendered({ & $refreshGrid })
    try {
        [void]$dialog.ShowDialog()
    }
    finally {
        try { $routeLoadTimer.Stop() } catch {}
        try { & $stopRouteWorker } catch {}
        $script:RouteManagerActive = $false
        $script:WpfRouteManagerWindow = $null
        $script:RouteManagerRoutes=@()
    }
}




# ---------------- BACKGROUND ROUTE LOADER ----------------
function Invoke-KcmRouteWorker {
    param(
        [Parameter(Mandatory)][string]$OutputPath,
        [int]$ParentProcessId = 0
    )
    if ([string]::IsNullOrWhiteSpace($OutputPath)) { return }
    try {
        if ($ParentProcessId -gt 0 -and $null -eq (Get-Process -Id $ParentProcessId -ErrorAction SilentlyContinue)) { return }
        try {
            $routes = @(Get-KeeneticStaticRoutes)
            $payload = [pscustomobject]@{
                Ok = $true
                Error = ''
                LoadedAt = (Get-Date).ToUniversalTime().ToString('o')
                Routes = $routes
            }
        }
        catch {
            try { Close-KeeneticSession } catch {}
            $payload = [pscustomobject]@{
                Ok = $false
                Error = $_.Exception.Message
                LoadedAt = (Get-Date).ToUniversalTime().ToString('o')
                Routes = @()
            }
        }
        $tmp = "$OutputPath.$PID.tmp"
        $payload | Export-Clixml -LiteralPath $tmp -Depth 5 -Force
        Move-Item -LiteralPath $tmp -Destination $OutputPath -Force
    }
    finally {
        try { Close-KeeneticSession } catch {}
    }
}

# ---------------- BACKGROUND STATUS WORKER ----------------
function Write-KcmStatusWorkerRequest {
    param(
        [Parameter(Mandatory)][string]$InterfaceName,
        [switch]$ForceRoutes
    )
    if ([string]::IsNullOrWhiteSpace($InterfaceName)) { return }
    $payload = [pscustomobject]@{
        Interface = $InterfaceName
        ForceRoutes = [bool]$ForceRoutes
        RequestedAt = (Get-Date).ToUniversalTime().ToString('o')
    }
    $json = $payload | ConvertTo-Json -Compress
    [IO.File]::WriteAllText($StatusWorkerRequestPath, $json, [Text.UTF8Encoding]::new($false))
}

function Request-KcmStatusRefresh {
    param([switch]$ForceRoutes)
    if ($null -eq $wireGuardInterfaceCombo) { return }
    $interfaceName = [string]$wireGuardInterfaceCombo.SelectedItem
    if ([string]::IsNullOrWhiteSpace($interfaceName)) { return }
    Write-KcmStatusWorkerRequest -InterfaceName $interfaceName -ForceRoutes:$ForceRoutes
}

function Invoke-KcmStatusWorker {
    param([int]$ParentProcessId = 0)

    $nextPollAt = [datetime]::MinValue
    $pollBackoffSeconds = 0
    $lastInterface = ''
    $lastRequestStamp = ''
    $lastRouteCount = -1
    $lastRouteAt = [datetime]::MinValue

    try {
        while ($true) {
            if ($ParentProcessId -gt 0) {
                $parent = Get-Process -Id $ParentProcessId -ErrorAction SilentlyContinue
                if ($null -eq $parent) { break }
            }

            $interfaceName = ''
            $requestStamp = ''
            $forceRoutes = $false
            try {
                if (Test-Path -LiteralPath $StatusWorkerRequestPath) {
                    $req = (Get-Content -LiteralPath $StatusWorkerRequestPath -Raw -ErrorAction Stop) | ConvertFrom-Json
                    $interfaceName = [string]$req.Interface
                    $requestStamp = [string]$req.RequestedAt
                    if ($requestStamp -ne $lastRequestStamp) {
                        $forceRoutes = [bool]$req.ForceRoutes
                        $lastRequestStamp = $requestStamp
                    }
                }
            }
            catch {}

            if ([string]::IsNullOrWhiteSpace($interfaceName) -or $interfaceName -notmatch '^Wireguard\d+$') {
                Start-Sleep -Seconds 1
                continue
            }

            if ($interfaceName -ne $lastInterface) {
                $pollBackoffSeconds = 0
                $lastInterface = $interfaceName
                $lastRouteCount = -1
                $lastRouteAt = [datetime]::MinValue
                $forceRoutes = $true
            }

            $now = [datetime]::UtcNow
            if (-not $forceRoutes -and $now -lt $nextPollAt) {
                Start-Sleep -Seconds 1
                continue
            }
            try {
                $runtime = Get-WireGuardRuntimeStatus -InterfaceName $interfaceName
                $pollBackoffSeconds = 0

                if ($forceRoutes -or (($now - $lastRouteAt).TotalSeconds -ge $StatusWorkerRouteRefreshSeconds)) {
                    $lastRouteAt = $now
                    try {
                        $lastRouteCount = Get-WireGuardCurrentRouteCount -InterfaceName $interfaceName -Force
                    }
                    catch {
                        # Keep the previous route count if the large running-config request fails once.
                    }
                }

                $result = [pscustomobject]@{
                    Interface = $runtime.Interface
                    Connected = [bool]$runtime.Connected
                    LinkUp = [bool]$runtime.LinkUp
                    Online = [bool]$runtime.Online
                    HasHandshake = [bool]$runtime.HasHandshake
                    LastHandshakeSeconds = [int64]$runtime.LastHandshakeSeconds
                    Endpoint = [string]$runtime.Endpoint
                    RemoteEndpoint = [string]$runtime.RemoteEndpoint
                    RouteCount = [int]$lastRouteCount
                    UpdatedAt = $now.ToUniversalTime().ToString('o')
                    Error = ''
                }
            }
            catch {
                try { Close-KeeneticSession } catch {}
                $pollBackoffSeconds = [Math]::Min(60, [Math]::Max(10, 2 * $pollBackoffSeconds))
                $result = [pscustomobject]@{
                    Interface = $interfaceName
                    Connected = $false
                    LinkUp = $false
                    Online = $false
                    HasHandshake = $false
                    LastHandshakeSeconds = -1
                    Endpoint = ''
                    RemoteEndpoint = ''
                    RouteCount = [int]$lastRouteCount
                    UpdatedAt = $now.ToUniversalTime().ToString('o')
                    Error = $_.Exception.Message
                }
            }

            try {
                $json = $result | ConvertTo-Json -Compress
                $tmp = "$StatusWorkerResultPath.$PID.tmp"
                [IO.File]::WriteAllText($tmp, $json, [Text.UTF8Encoding]::new($false))
                Move-Item -LiteralPath $tmp -Destination $StatusWorkerResultPath -Force
            }
            catch {}

            $nextPollAt = [datetime]::UtcNow.AddSeconds([Math]::Max($StatusWorkerPollSeconds, $pollBackoffSeconds))
            Start-Sleep -Seconds 1
        }
    }
    finally {
        try { Close-KeeneticSession } catch {}
    }
}

function Stop-KcmStatusWorker {
    try {
        if ($null -ne $script:StatusWorkerProcess) {
            try {
                if (-not $script:StatusWorkerProcess.HasExited) {
                    Stop-Process -Id $script:StatusWorkerProcess.Id -Force -ErrorAction SilentlyContinue
                }
            } catch {}
            try { $script:StatusWorkerProcess.Dispose() } catch {}
        }
    }
    finally { $script:StatusWorkerProcess = $null }
}

function Start-KcmStatusWorker {
    if ($StatusWorker -or -not $autoPollCheck.IsChecked -or $script:KcmUiOperationActive -or $script:RouteManagerActive) { return }
    if ([datetime]::UtcNow -lt $script:StatusWorkerRetryAt) { return }
    if ([string]$wireGuardInterfaceCombo.SelectedItem -notmatch '^Wireguard\d+$') { return }
    if (-not (Test-Path -LiteralPath $CredentialPath)) { return }
    if ([string]::IsNullOrWhiteSpace($PSCommandPath)) { return }

    Stop-KcmStatusWorker
    try { Remove-Item -LiteralPath $StatusWorkerResultPath -Force -ErrorAction SilentlyContinue } catch {}
    $script:StatusWorkerRetryAt = [datetime]::UtcNow.AddSeconds(10)
    try {
        Request-KcmStatusRefresh -ForceRoutes
        $args = "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File `"$PSCommandPath`" -StatusWorker -ParentPid $PID"
        $script:StatusWorkerProcess = Start-Process -FilePath (Join-Path $PSHOME 'powershell.exe') -ArgumentList $args -WindowStyle Hidden -PassThru
        Write-Log ("Фоновый опрос статуса запущен, PID={0}." -f $script:StatusWorkerProcess.Id)
    }
    catch {
        $script:StatusWorkerProcess = $null
        Write-Log ("Не удалось запустить фоновый опрос статуса: {0}" -f $_.Exception.Message)
    }
}

function Invoke-KcmUiOperation {
    param([Parameter(Mandatory)][scriptblock]$Action)
    if ($script:KcmUiOperationActive -or $script:Busy -or $script:RouteManagerActive) { return }
    $script:KcmUiOperationActive = $true
    try {
        Stop-KcmStatusWorker
        $script:StatusWorkerRetryAt = [datetime]::MinValue
        & $Action
    }
    finally { $script:KcmUiOperationActive = $false }
}

function Update-WireGuardRuntimeStatusFromWorker {
    if ($null -eq $wireGuardStatusLabel -or $null -eq $wireGuardInterfaceCombo) { return }
    if (-not (Test-Path -LiteralPath $StatusWorkerResultPath)) { return }

    $interfaceName = [string]$wireGuardInterfaceCombo.SelectedItem
    if ([string]::IsNullOrWhiteSpace($interfaceName)) { return }

    try {
        $data = (Get-Content -LiteralPath $StatusWorkerResultPath -Raw -ErrorAction Stop) | ConvertFrom-Json
        if ([string]$data.Interface -ne $interfaceName) { return }

        if (-not [string]::IsNullOrWhiteSpace([string]$data.Error)) {
            $wireGuardStatusLabel.Text = "Статус ${interfaceName}: $([string]$data.Error)"
            $wireGuardStatusLabel.ForeColor = $KcmMuted
            return
        }

        $runtime = [pscustomobject]@{
            Interface = [string]$data.Interface
            Connected = [bool]$data.Connected
            LinkUp = [bool]$data.LinkUp
            Online = [bool]$data.Online
            HasHandshake = [bool]$data.HasHandshake
            LastHandshakeSeconds = [int64]$data.LastHandshakeSeconds
            Endpoint = [string]$data.Endpoint
            RemoteEndpoint = [string]$data.RemoteEndpoint
        }
        $routeCount = -1
        try { $routeCount = [int]$data.RouteCount } catch {}
        $wireGuardStatusLabel.Text = Format-WireGuardRuntimeStatus -Runtime $runtime -RouteCount $routeCount
        if ($runtime.Online) { $wireGuardStatusLabel.ForeColor = $KcmGreen }
        elseif ($runtime.Connected -or $runtime.LinkUp) { $wireGuardStatusLabel.ForeColor = $KcmYellow }
        else { $wireGuardStatusLabel.ForeColor = $KcmRed }
    }
    catch {
        # Worker can replace the tiny JSON file between read/parse; simply retry on the next UI tick.
    }
}

if ($RouteWorker) {
    Invoke-KcmRouteWorker -OutputPath $RouteWorkerOutputPath -ParentProcessId $ParentPid
    exit 0
}

if ($StatusWorker) {
    Invoke-KcmStatusWorker -ParentProcessId $ParentPid
    exit 0
}

# ---------------- WPF MAIN WINDOW ----------------
Add-Type -AssemblyName PresentationFramework
Add-Type -AssemblyName PresentationCore
Add-Type -AssemblyName WindowsBase
Add-Type -AssemblyName System.Xaml

$mutex = [Threading.Mutex]::new($false,'Local\KeeneticConfigManager_v2')
if (-not $mutex.WaitOne(0)) {
    [System.Windows.MessageBox]::Show('Keenetic Config Manager уже запущен.',$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Information) | Out-Null
    exit 0
}

function Convert-KcmDrawingColorToBrush {
    param($Color)
    try {
        if ($Color -is [System.Drawing.Color]) {
            return [System.Windows.Media.SolidColorBrush]::new([System.Windows.Media.Color]::FromArgb($Color.A,$Color.R,$Color.G,$Color.B))
        }
        if ($Color -is [System.Windows.Media.Brush]) { return $Color }
    } catch {}
    return [System.Windows.Media.Brushes]::White
}

function Add-KcmEnabledAlias {
    param([Parameter(Mandatory)]$Control)
    try {
        $Control | Add-Member -MemberType ScriptProperty -Name Enabled -Value { $this.IsEnabled } -SecondValue { param($v) $this.IsEnabled = [bool]$v } -Force
    } catch {}
}
function Add-KcmForeColorAlias {
    param([Parameter(Mandatory)]$Control)
    try {
        $Control | Add-Member -MemberType ScriptProperty -Name ForeColor -Value { $this.Foreground } -SecondValue { param($v) $this.Foreground = Convert-KcmDrawingColorToBrush $v } -Force
    } catch {}
}

[xml]$xaml = @'
<Window xmlns="http://schemas.microsoft.com/winfx/2006/xaml/presentation"
        xmlns:x="http://schemas.microsoft.com/winfx/2006/xaml"
        x:Name="RootWindow"
        Title="Keenetic Config Manager"
        Width="1030" Height="780"
        MinWidth="930" MinHeight="740"
        WindowStartupLocation="CenterScreen"
        WindowStyle="None" ResizeMode="CanResize"
        AllowsTransparency="True" Background="Transparent"
        UseLayoutRounding="True" SnapsToDevicePixels="True"
        FontFamily="Segoe UI" Foreground="#F4F8FC">
    <Window.Resources>
        <SolidColorBrush x:Key="Bg" Color="#020912"/>
        <SolidColorBrush x:Key="Panel" Color="#061321"/>
        <SolidColorBrush x:Key="Surface" Color="#0A1929"/>
        <SolidColorBrush x:Key="Surface2" Color="#0D2034"/>
        <SolidColorBrush x:Key="Border" Color="#28577E"/>
        <SolidColorBrush x:Key="BorderHot" Color="#2B9FFF"/>
        <SolidColorBrush x:Key="Muted" Color="#9AB0C5"/>
        <SolidColorBrush x:Key="BlueText" Color="#B9DBFA"/>
        <SolidColorBrush x:Key="Green" Color="#31EAA4"/>
        <SolidColorBrush x:Key="Yellow" Color="#FFC928"/>

        <Style x:Key="TitleButton" TargetType="Button">
            <Setter Property="Width" Value="50"/><Setter Property="Height" Value="44"/>
            <Setter Property="Margin" Value="0"/><Setter Property="Foreground" Value="#DDEAF4"/>
            <Setter Property="Background" Value="Transparent"/><Setter Property="BorderThickness" Value="0"/>
            <Setter Property="FontSize" Value="17"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Focusable" Value="False"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="Button">
                    <Border x:Name="b" Width="44" Height="34" HorizontalAlignment="Center" VerticalAlignment="Center"
                            Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="8">
                        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True">
                            <Setter TargetName="b" Property="Background" Value="#0C2234"/>
                            <Setter TargetName="b" Property="BorderBrush" Value="#285A7D"/>
                            <Setter Property="Foreground" Value="#8FD1FF"/>
                        </Trigger>
                        <Trigger Property="IsPressed" Value="True">
                            <Setter TargetName="b" Property="Background" Value="#12344D"/>
                            <Setter TargetName="b" Property="BorderBrush" Value="#3A8BC1"/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>

        <Style x:Key="CloseTitleButton" TargetType="Button" BasedOn="{StaticResource TitleButton}">
            <Setter Property="FontSize" Value="21"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="Button">
                    <Border x:Name="b" Width="44" Height="34" HorizontalAlignment="Center" VerticalAlignment="Center"
                            Background="Transparent" BorderBrush="Transparent" BorderThickness="1" CornerRadius="8">
                        <ContentPresenter HorizontalAlignment="Center" VerticalAlignment="Center"/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True">
                            <Setter TargetName="b" Property="Background" Value="#2A1118"/>
                            <Setter TargetName="b" Property="BorderBrush" Value="#6F2B3A"/>
                            <Setter Property="Foreground" Value="#FF9EAA"/>
                        </Trigger>
                        <Trigger Property="IsPressed" Value="True">
                            <Setter TargetName="b" Property="Background" Value="#431821"/>
                            <Setter TargetName="b" Property="BorderBrush" Value="#A33D50"/>
                        </Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>

        <Style x:Key="NeonButton" TargetType="Button">
            <Setter Property="Height" Value="48"/>
            <Setter Property="Foreground" Value="#F1F6FA"/>
            <Setter Property="Background" Value="#0B1A2A"/>
            <Setter Property="BorderBrush" Value="#315C80"/>
            <Setter Property="BorderThickness" Value="1"/>
            <Setter Property="FontSize" Value="14"/>
            <Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Padding" Value="14,0"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="Button">
                    <Border x:Name="Outer" CornerRadius="11" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}">
                        <Grid Margin="4,0">
                            <Grid.ColumnDefinitions><ColumnDefinition Width="42"/><ColumnDefinition Width="*"/><ColumnDefinition Width="12"/></Grid.ColumnDefinitions>
                            <TextBlock Grid.Column="0" Text="{TemplateBinding Tag}" FontFamily="Segoe MDL2 Assets" FontSize="20" Foreground="#78BFFF" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                            <TextBlock Grid.Column="1" Text="{TemplateBinding Content}" Foreground="{TemplateBinding Foreground}" FontSize="{TemplateBinding FontSize}" FontWeight="Medium" HorizontalAlignment="Center" VerticalAlignment="Center"/>
                        </Grid>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True">
                            <Setter TargetName="Outer" Property="BorderBrush" Value="#38A8FF"/>
                            <Setter TargetName="Outer" Property="Background" Value="#10263C"/>
                        </Trigger>
                        <Trigger Property="IsPressed" Value="True"><Setter TargetName="Outer" Property="Background" Value="#153A5D"/></Trigger>
                        <Trigger Property="IsEnabled" Value="False"><Setter TargetName="Outer" Property="Opacity" Value="0.38"/></Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>
        <Style x:Key="AccentButton" TargetType="Button" BasedOn="{StaticResource NeonButton}">
            <Setter Property="Background" Value="#0B3A68"/><Setter Property="BorderBrush" Value="#2CA6FF"/>
            <Style.Triggers>
                <Trigger Property="IsEnabled" Value="False">
                    <Setter Property="Background" Value="#0B1A2A"/>
                    <Setter Property="BorderBrush" Value="#315C80"/>
                    <Setter Property="Foreground" Value="#9AAABA"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <Style x:Key="DarkTextBox" TargetType="TextBox">
            <Setter Property="Background" Value="#081522"/><Setter Property="Foreground" Value="#EDF5FC"/>
            <Setter Property="CaretBrush" Value="#44ADFF"/><Setter Property="BorderBrush" Value="#2B4F6B"/>
            <Setter Property="BorderThickness" Value="1"/><Setter Property="Padding" Value="12,8"/>
            <Setter Property="FontSize" Value="14"/><Setter Property="SelectionBrush" Value="#245A84"/>
        </Style>

        <!-- Dark scrollbar used by config preview and other main-window ScrollViewers. -->
        <ControlTemplate x:Key="MainScrollPageButtonTemplate" TargetType="{x:Type RepeatButton}">
            <Border Background="Transparent"/>
        </ControlTemplate>
        <Style x:Key="MainVerticalScrollThumb" TargetType="{x:Type Thumb}">
            <Setter Property="MinHeight" Value="52"/>
            <Setter Property="MinWidth" Value="12"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="{x:Type Thumb}">
                    <Border x:Name="ThumbBg" Background="#294D69" CornerRadius="7" Margin="2,2" MinHeight="52" MinWidth="10"/>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ThumbBg" Property="Background" Value="#39749A"/></Trigger>
                        <Trigger Property="IsDragging" Value="True"><Setter TargetName="ThumbBg" Property="Background" Value="#48A9E8"/></Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>
        <Style x:Key="MainHorizontalScrollThumb" TargetType="{x:Type Thumb}">
            <Setter Property="MinWidth" Value="38"/>
            <Setter Property="MinHeight" Value="12"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="{x:Type Thumb}">
                    <Border x:Name="ThumbBg" Background="#294D69" CornerRadius="6" Margin="2,2" MinWidth="38" MinHeight="10"/>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="ThumbBg" Property="Background" Value="#39749A"/></Trigger>
                        <Trigger Property="IsDragging" Value="True"><Setter TargetName="ThumbBg" Property="Background" Value="#48A9E8"/></Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>
        <ControlTemplate x:Key="MainVerticalScrollBarTemplate" TargetType="{x:Type ScrollBar}">
            <Border Background="#061321" CornerRadius="8" Padding="1">
                <Track x:Name="PART_Track" IsDirectionReversed="True" Focusable="False" Orientation="Vertical" Margin="0">
                    <Track.DecreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageUpCommand}" Template="{StaticResource MainScrollPageButtonTemplate}" Focusable="False"/></Track.DecreaseRepeatButton>
                    <Track.Thumb><Thumb Style="{StaticResource MainVerticalScrollThumb}"/></Track.Thumb>
                    <Track.IncreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageDownCommand}" Template="{StaticResource MainScrollPageButtonTemplate}" Focusable="False"/></Track.IncreaseRepeatButton>
                </Track>
            </Border>
        </ControlTemplate>
        <ControlTemplate x:Key="MainHorizontalScrollBarTemplate" TargetType="{x:Type ScrollBar}">
            <Grid Background="#061321">
                <Track x:Name="PART_Track" IsDirectionReversed="False" Focusable="False" Orientation="Horizontal">
                    <Track.DecreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageLeftCommand}" Template="{StaticResource MainScrollPageButtonTemplate}" Focusable="False"/></Track.DecreaseRepeatButton>
                    <Track.Thumb><Thumb Style="{StaticResource MainHorizontalScrollThumb}"/></Track.Thumb>
                    <Track.IncreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageRightCommand}" Template="{StaticResource MainScrollPageButtonTemplate}" Focusable="False"/></Track.IncreaseRepeatButton>
                </Track>
            </Grid>
        </ControlTemplate>
        <Style TargetType="{x:Type ScrollBar}">
            <Setter Property="Background" Value="Transparent"/>
            <Setter Property="Width" Value="16"/>
            <Setter Property="Margin" Value="0,2,3,2"/>
            <Setter Property="Template" Value="{StaticResource MainVerticalScrollBarTemplate}"/>
            <Style.Triggers>
                <Trigger Property="Orientation" Value="Horizontal">
                    <Setter Property="Width" Value="Auto"/>
                    <Setter Property="Height" Value="15"/>
                    <Setter Property="Margin" Value="4,0,4,3"/>
                    <Setter Property="Template" Value="{StaticResource MainHorizontalScrollBarTemplate}"/>
                </Trigger>
            </Style.Triggers>
        </Style>

        <!-- Dedicated external scrollbar for the main .conf preview. -->
        <Style x:Key="PreviewExternalThumbStyle" TargetType="{x:Type Thumb}">
            <Setter Property="Height" Value="46"/>
            <Setter Property="MinHeight" Value="46"/>
            <Setter Property="MinWidth" Value="14"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type Thumb}">
                        <Border x:Name="PreviewThumbBg" Background="#326B92" CornerRadius="7" Margin="2,0" MinHeight="46" MinWidth="12">
                            <Border.Effect><DropShadowEffect Color="#007ACC" BlurRadius="6" ShadowDepth="0" Opacity="0.16"/></Border.Effect>
                        </Border>
                        <ControlTemplate.Triggers>
                            <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="PreviewThumbBg" Property="Background" Value="#4386B1"/></Trigger>
                            <Trigger Property="IsDragging" Value="True"><Setter TargetName="PreviewThumbBg" Property="Background" Value="#52B5F5"/></Trigger>
                        </ControlTemplate.Triggers>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>
        <Style x:Key="PreviewExternalScrollBarStyle" TargetType="{x:Type ScrollBar}">
            <Setter Property="Width" Value="18"/>
            <Setter Property="MinWidth" Value="18"/>
            <Setter Property="Background" Value="#071521"/>
            <Setter Property="Margin" Value="0"/>
            <Setter Property="Template">
                <Setter.Value>
                    <ControlTemplate TargetType="{x:Type ScrollBar}">
                        <Border Background="#071521" BorderBrush="#183B56" BorderThickness="1,0,0,0" CornerRadius="0,9,9,0" Padding="0,3,0,3">
                            <Track x:Name="PART_Track" Orientation="Vertical" IsDirectionReversed="True" Focusable="False" Margin="0" ViewportSize="NaN">
                                <Track.DecreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageUpCommand}" Template="{StaticResource MainScrollPageButtonTemplate}" Focusable="False"/></Track.DecreaseRepeatButton>
                                <Track.Thumb><Thumb Style="{StaticResource PreviewExternalThumbStyle}"/></Track.Thumb>
                                <Track.IncreaseRepeatButton><RepeatButton Command="{x:Static ScrollBar.PageDownCommand}" Template="{StaticResource MainScrollPageButtonTemplate}" Focusable="False"/></Track.IncreaseRepeatButton>
                            </Track>
                        </Border>
                    </ControlTemplate>
                </Setter.Value>
            </Setter>
        </Style>

        <Style x:Key="DarkCombo" TargetType="ComboBox">
            <Setter Property="Foreground" Value="#F3F7FA"/><Setter Property="Background" Value="#0B1A2A"/>
            <Setter Property="BorderBrush" Value="#315C80"/><Setter Property="BorderThickness" Value="1"/>
            <Setter Property="Padding" Value="12,6"/><Setter Property="FontSize" Value="14"/>
            <Setter Property="Height" Value="48"/><Setter Property="Cursor" Value="Hand"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="ComboBox">
                    <Grid>
                        <Border x:Name="Bd" Background="{TemplateBinding Background}" BorderBrush="{TemplateBinding BorderBrush}" BorderThickness="{TemplateBinding BorderThickness}" CornerRadius="10"/>
                        <Grid Margin="12,0,10,0">
                            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="32"/></Grid.ColumnDefinitions>
                            <ContentPresenter VerticalAlignment="Center" Content="{TemplateBinding SelectionBoxItem}" ContentTemplate="{TemplateBinding SelectionBoxItemTemplate}" ContentTemplateSelector="{TemplateBinding ItemTemplateSelector}"/>
                            <TextBlock Grid.Column="1" Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" Foreground="#9FC9EC" HorizontalAlignment="Center" VerticalAlignment="Center" FontSize="13"/>
                        </Grid>
                        <ToggleButton x:Name="Toggle" Background="Transparent" BorderThickness="0" Focusable="False" IsChecked="{Binding IsDropDownOpen, RelativeSource={RelativeSource TemplatedParent}, Mode=TwoWay}">
                            <ToggleButton.Template><ControlTemplate TargetType="ToggleButton"><Border Background="Transparent"/></ControlTemplate></ToggleButton.Template>
                        </ToggleButton>
                        <Popup x:Name="Popup" Placement="Bottom" IsOpen="{TemplateBinding IsDropDownOpen}" AllowsTransparency="True" Focusable="False" PopupAnimation="Fade">
                            <Border Background="#091827" BorderBrush="#2D638F" BorderThickness="1" CornerRadius="8" Margin="0,4,0,0" MinWidth="{Binding ActualWidth, RelativeSource={RelativeSource TemplatedParent}}">
                                <ScrollViewer Margin="4" SnapsToDevicePixels="True"><StackPanel IsItemsHost="True" KeyboardNavigation.DirectionalNavigation="Contained"/></ScrollViewer>
                            </Border>
                        </Popup>
                    </Grid>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsMouseOver" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#3CA9FF"/><Setter TargetName="Bd" Property="Background" Value="#0D2134"/></Trigger>
                        <Trigger Property="IsDropDownOpen" Value="True"><Setter TargetName="Bd" Property="BorderBrush" Value="#47B5FF"/><Setter TargetName="Bd" Property="Background" Value="#0D2134"/></Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>
        <Style TargetType="ComboBoxItem">
            <Setter Property="Foreground" Value="#F0F6FB"/><Setter Property="Background" Value="Transparent"/><Setter Property="Padding" Value="10,8"/>
            <Setter Property="Template"><Setter.Value>
                <ControlTemplate TargetType="ComboBoxItem">
                    <Border x:Name="ItemBg" Background="{TemplateBinding Background}" CornerRadius="6" Padding="{TemplateBinding Padding}">
                        <ContentPresenter/>
                    </Border>
                    <ControlTemplate.Triggers>
                        <Trigger Property="IsHighlighted" Value="True"><Setter TargetName="ItemBg" Property="Background" Value="#153654"/></Trigger>
                        <Trigger Property="IsSelected" Value="True"><Setter TargetName="ItemBg" Property="Background" Value="#0E4B79"/></Trigger>
                    </ControlTemplate.Triggers>
                </ControlTemplate>
            </Setter.Value></Setter>
        </Style>
    </Window.Resources>

    <Border x:Name="WindowBorder" CornerRadius="18" BorderThickness="1" BorderBrush="#3576A4" Background="#020912" SnapsToDevicePixels="True">
        <Border.Effect><DropShadowEffect Color="#007ACC" BlurRadius="28" ShadowDepth="0" Opacity="0.28"/></Border.Effect>
        <Grid>
            <Grid.RowDefinitions><RowDefinition Height="56"/><RowDefinition Height="*"/></Grid.RowDefinitions>

            <Border x:Name="TitleBar" Grid.Row="0" Background="#030B14" CornerRadius="17,17,0,0">
                <Grid>
                    <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="166"/></Grid.ColumnDefinitions>
                    <StackPanel Orientation="Horizontal" VerticalAlignment="Center" Margin="18,0,0,0">
                        <TextBlock Text="Keenetic Config Manager   2.1.0" FontSize="16" Foreground="#EAF2F9" VerticalAlignment="Center"/>
                    </StackPanel>
                    <StackPanel Grid.Column="1" Orientation="Horizontal" HorizontalAlignment="Right" Margin="0,0,8,0">
                        <Button x:Name="MinimizeButton" Style="{StaticResource TitleButton}" Content="—"/>
                        <Button x:Name="MaximizeButton" Style="{StaticResource TitleButton}" Content="□" FontSize="16"/>
                        <Button x:Name="WindowCloseButton" Style="{StaticResource CloseTitleButton}" Content="×"/>
                    </StackPanel>
                </Grid>
            </Border>

            <Border Grid.Row="1" Margin="18,4,18,18" Background="#061321" BorderBrush="#173C5B" BorderThickness="1" CornerRadius="16">
                <Grid Margin="28,24,28,22">
                    <Grid.RowDefinitions>
                        <RowDefinition Height="Auto"/><RowDefinition Height="18"/><RowDefinition Height="52"/><RowDefinition Height="14"/>
                        <RowDefinition Height="44"/><RowDefinition Height="12"/><RowDefinition Height="104"/><RowDefinition Height="12"/>
                        <RowDefinition Height="34"/><RowDefinition Height="10"/><RowDefinition Height="Auto"/><RowDefinition Height="*"/><RowDefinition Height="72"/>
                    </Grid.RowDefinitions>

                    <StackPanel Grid.Row="0">
                        <TextBlock Text="Keenetic WireGuard / AmneziaWG Updater" FontSize="27" FontWeight="SemiBold" Foreground="#F7FAFD"/>
                        <Grid Margin="0,16,0,0"><Rectangle Height="1" Fill="#173C5B"/><Rectangle Height="2" Width="135" HorizontalAlignment="Left" Fill="#2C9FFF"/></Grid>
                    </StackPanel>

                    <Grid Grid.Row="2">
                        <Grid.ColumnDefinitions><ColumnDefinition Width="105"/><ColumnDefinition Width="230"/><ColumnDefinition Width="20"/><ColumnDefinition Width="230"/><ColumnDefinition Width="20"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                        <TextBlock Text="Интерфейс:" VerticalAlignment="Center" FontSize="14" Foreground="#E6EEF5"/>
                        <ComboBox x:Name="InterfaceCombo" Grid.Column="1" Style="{StaticResource DarkCombo}"/>
                        <Button x:Name="RefreshButton" Grid.Column="3" Style="{StaticResource NeonButton}" Tag="&#xE72C;" Content="Обновить список"/>
                        <Button x:Name="BrowseButton" Grid.Column="5" Style="{StaticResource NeonButton}" Tag="&#xE8B7;" Content="Выбрать .conf"/>
                    </Grid>

                    <Border Grid.Row="4" Background="#081522" BorderBrush="#274A67" BorderThickness="1" CornerRadius="9">
                        <TextBox x:Name="PathBox" Style="{StaticResource DarkTextBox}" BorderThickness="0" Background="Transparent" IsReadOnly="True" Text="Файл не выбран" VerticalContentAlignment="Center"/>
                    </Border>

                    <Border x:Name="DropZone" Grid.Row="6" Background="#04101B" BorderBrush="#285B82" BorderThickness="1" CornerRadius="11" AllowDrop="True" SnapsToDevicePixels="True" ClipToBounds="True">
                        <Grid>
                            <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="18"/></Grid.ColumnDefinitions>
                            <ScrollViewer x:Name="PreviewScroll" Grid.Column="0" Margin="1" Background="Transparent" BorderThickness="0" VerticalScrollBarVisibility="Hidden" HorizontalScrollBarVisibility="Disabled" CanContentScroll="False">
                                <TextBlock x:Name="PreviewBox" TextWrapping="Wrap" Padding="13,11,10,11" Foreground="#EDF5FC" FontSize="14" Background="Transparent" AllowDrop="True"
                                           Text="Перетащите .conf сюда или нажмите «Выбрать .conf».&#x0a;Поддерживаются WireGuard, AmneziaWG 2.0 и 3.x."/>
                            </ScrollViewer>
                            <ScrollBar x:Name="PreviewExternalScroll" Grid.Column="1" Orientation="Vertical" Style="{StaticResource PreviewExternalScrollBarStyle}"
                                       Minimum="0" Maximum="0" Value="0" SmallChange="16" LargeChange="48" Visibility="Hidden"/>
                        </Grid>
                    </Border>

                    <Grid Grid.Row="8">
                        <TextBlock x:Name="RollbackState" Text="Резервная копия создаётся автоматически" Foreground="#FFC928" FontSize="15" FontWeight="SemiBold" VerticalAlignment="Center"/>
                        <CheckBox x:Name="AutoPollCheck" Content="Фоновый опрос WireGuard" IsChecked="False" Foreground="#C7DDF0" FontSize="14"
                                  ToolTip="Проверять состояние каждые 5 секунд до закрытия программы" HorizontalAlignment="Right" VerticalAlignment="Center"/>
                    </Grid>

                    <Grid Grid.Row="10">
                        <Grid.RowDefinitions>
                            <RowDefinition Height="50"/><RowDefinition Height="10"/>
                            <RowDefinition Height="50"/><RowDefinition Height="10"/>
                            <RowDefinition Height="Auto"/>
                        </Grid.RowDefinitions>
                        <Grid.ColumnDefinitions><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/><ColumnDefinition Width="14"/><ColumnDefinition Width="*"/></Grid.ColumnDefinitions>
                        <Button x:Name="BaselineButton" Grid.Row="0" Grid.Column="0" Style="{StaticResource NeonButton}" Tag="&#xE823;" Content="Сделать rollback-базой" IsEnabled="False" Visibility="Collapsed"/>
                        <Button x:Name="ApplyButton" Grid.Row="0" Grid.Column="0" Grid.ColumnSpan="5" Style="{StaticResource AccentButton}" Tag="&#xE83D;" Content="Обновить конфиг" IsEnabled="False"/>
                        <Button x:Name="RollbackButton" Grid.Row="0" Grid.Column="4" Style="{StaticResource NeonButton}" Tag="&#xE7A7;" Content="Откатить обновление" IsEnabled="False" Visibility="Collapsed"/>

                        <Button x:Name="RoutesButton" Grid.Row="2" Grid.ColumnSpan="5" Style="{StaticResource NeonButton}" Tag="&#xE8F0;" Content="Маршруты"/>

                        <Border x:Name="AdvancedGroup" Grid.Row="4" Grid.ColumnSpan="5" Background="#061523" BorderBrush="#214E70" BorderThickness="1" CornerRadius="10">
                            <Grid>
                                <Grid.RowDefinitions><RowDefinition Height="34"/><RowDefinition Height="Auto"/></Grid.RowDefinitions>
                                <Border x:Name="AdvancedToggle" Grid.Row="0" Background="Transparent" Cursor="Hand" CornerRadius="9">
                                    <Grid>
                                        <StackPanel Orientation="Horizontal" HorizontalAlignment="Center" VerticalAlignment="Center">
                                            <TextBlock x:Name="AdvancedArrow" Text="&#xE70D;" FontFamily="Segoe MDL2 Assets" Foreground="#78BFFF" FontSize="13" Margin="0,0,9,0"/>
                                            <TextBlock Text="Дополнительные инструменты" Foreground="#9AB0C5" FontSize="13.2" FontWeight="Medium"/>
                                        </StackPanel>
                                    </Grid>
                                </Border>
                                <Border x:Name="AdvancedPanel" Grid.Row="1" Visibility="Collapsed" Background="#071725" BorderBrush="#173C5B" BorderThickness="0,1,0,0" Padding="8" CornerRadius="0,0,9,9">
                                    <Grid>
                                        <Grid.ColumnDefinitions>
                                            <ColumnDefinition Width="*"/><ColumnDefinition Width="10"/><ColumnDefinition Width="*"/><ColumnDefinition Width="10"/>
                                            <ColumnDefinition Width="*"/><ColumnDefinition Width="10"/><ColumnDefinition Width="*"/>
                                        </Grid.ColumnDefinitions>
                                        <Button x:Name="CredentialButton" Grid.Column="0" Style="{StaticResource NeonButton}" Tag="&#xE839;" Content="Доступ Keenetic"/>
                                        <Button x:Name="BackupButton" Grid.Column="2" Style="{StaticResource NeonButton}" Tag="&#xE7F1;" Content="Safety-бэкапы"/>
                                        <Button x:Name="StartupButton" Grid.Column="4" Style="{StaticResource NeonButton}" Tag="&#xE7E8;" Content="Startup-config"/>
                                        <Button x:Name="LogButton" Grid.Column="6" Style="{StaticResource NeonButton}" Tag="&#xE8A5;" Content="Лог"/>
                                    </Grid>
                                </Border>
                            </Grid>
                        </Border>
                    </Grid>

                    <Border Grid.Row="12" Background="#041724" BorderBrush="#173B58" BorderThickness="1" CornerRadius="10">
                        <TextBlock x:Name="StatusText" Margin="14,10" Text="Получаем состояние Keenetic…" TextWrapping="Wrap" Foreground="#9AB0C5" FontSize="13.2" VerticalAlignment="Center"/>
                    </Border>
                </Grid>
            </Border>
        </Grid>
    </Border>
</Window>
'@

$reader = [System.Xml.XmlNodeReader]::new($xaml)
$wpfWindow = [Windows.Markup.XamlReader]::Load($reader)
$script:WpfMainWindow = $wpfWindow

# Bind named controls to the same variable names used by the proven WG backend.
$wireGuardInterfaceCombo = $wpfWindow.FindName('InterfaceCombo')
$wireGuardRefreshButton = $wpfWindow.FindName('RefreshButton')
$autoPollCheck = $wpfWindow.FindName('AutoPollCheck')
$wireGuardBrowseButton = $wpfWindow.FindName('BrowseButton')
$wireGuardConfigPathBox = $wpfWindow.FindName('PathBox')
$wireGuardPreviewBox = $wpfWindow.FindName('PreviewBox')
$previewScroll = $wpfWindow.FindName('PreviewScroll')
$previewExternalScroll = $wpfWindow.FindName('PreviewExternalScroll')
$wireGuardBaselineStateLabel = $wpfWindow.FindName('RollbackState')
$wireGuardBaselineButton = $wpfWindow.FindName('BaselineButton')
$wireGuardApplyButton = $wpfWindow.FindName('ApplyButton')
$wireGuardRollbackButton = $wpfWindow.FindName('RollbackButton')
$credentialButton = $wpfWindow.FindName('CredentialButton')
$wireGuardBackupButton = $wpfWindow.FindName('BackupButton')
$wireGuardRestoreButton = $wpfWindow.FindName('StartupButton')
$logButton = $wpfWindow.FindName('LogButton')
$routeManagerButton = $wpfWindow.FindName('RoutesButton')
$advancedToggle = $wpfWindow.FindName('AdvancedToggle')
$advancedArrow = $wpfWindow.FindName('AdvancedArrow')
$advancedPanel = $wpfWindow.FindName('AdvancedPanel')
$wireGuardStatusLabel = $wpfWindow.FindName('StatusText')
$dropZone = $wpfWindow.FindName('DropZone')

foreach ($b in @($wireGuardRefreshButton,$wireGuardBrowseButton,$wireGuardBaselineButton,$wireGuardApplyButton,$wireGuardRollbackButton,$credentialButton,$wireGuardBackupButton,$wireGuardRestoreButton,$logButton,$routeManagerButton)) { Add-KcmEnabledAlias $b }
foreach ($t in @($wireGuardBaselineStateLabel,$wireGuardStatusLabel)) { Add-KcmForeColorAlias $t }

# External scrollbar for the main .conf preview. The stock ScrollViewer bar is hidden.
$previewScrollState = [pscustomobject]@{ Syncing = $false }
$syncPreviewExternalScroll = {
    try {
        if ($null -eq $previewScroll -or $null -eq $previewExternalScroll) { return }
        $previewScrollState.Syncing = $true
        $max = [Math]::Max(0.0,[double]$previewScroll.ScrollableHeight)
        $previewExternalScroll.Minimum = 0
        $previewExternalScroll.Maximum = $max
        $previewExternalScroll.LargeChange = [Math]::Max(16.0,[double]$previewScroll.ViewportHeight)
        $previewExternalScroll.SmallChange = 16
        $previewExternalScroll.Value = [Math]::Min($max,[Math]::Max(0.0,[double]$previewScroll.VerticalOffset))
        $previewExternalScroll.IsEnabled = ($max -gt 0)
        $previewExternalScroll.Visibility = if ($max -gt 0) { [System.Windows.Visibility]::Visible } else { [System.Windows.Visibility]::Hidden }
        $previewScrollState.Syncing = $false
    } catch { $previewScrollState.Syncing = $false }
}
if ($null -ne $previewExternalScroll) {
    $previewExternalScroll.Add_ValueChanged({
        try {
            if ($previewScrollState.Syncing -or $null -eq $previewScroll) { return }
            $previewScrollState.Syncing = $true
            $previewScroll.ScrollToVerticalOffset([double]$previewExternalScroll.Value)
            $previewScrollState.Syncing = $false
        } catch { $previewScrollState.Syncing = $false }
    })
}
if ($null -ne $previewScroll) {
    $previewScroll.Add_ScrollChanged({ if (-not $previewScrollState.Syncing) { & $syncPreviewExternalScroll } })
    $previewScroll.Add_SizeChanged({ & $syncPreviewExternalScroll })
}
if ($null -ne $wireGuardPreviewBox) {
    $wireGuardPreviewBox.Add_SizeChanged({ & $syncPreviewExternalScroll })
}
$wpfWindow.Add_ContentRendered({ & $syncPreviewExternalScroll })

# App icon for taskbar/titlebar.
try {
    $icoPath = Join-Path (Split-Path -Parent $PSCommandPath) 'Keenetic-Config-Manager.ico'
    if (Test-Path -LiteralPath $icoPath) { $wpfWindow.Icon = [System.Windows.Media.Imaging.BitmapFrame]::Create([Uri]$icoPath) }
} catch {}

# Native-like resizing/caption behavior while keeping our custom chrome.
try {
    Add-Type -AssemblyName PresentationFramework
    $chrome = [System.Windows.Shell.WindowChrome]::new()
    $chrome.CaptionHeight = 56
    $chrome.ResizeBorderThickness = [System.Windows.Thickness]::new(7)
    $chrome.CornerRadius = [System.Windows.CornerRadius]::new(0)
    $chrome.GlassFrameThickness = [System.Windows.Thickness]::new(0)
    $chrome.UseAeroCaptionButtons = $false
    [System.Windows.Shell.WindowChrome]::SetWindowChrome($wpfWindow,$chrome)
    foreach ($name in @('MinimizeButton','MaximizeButton','WindowCloseButton')) {
        [System.Windows.Shell.WindowChrome]::SetIsHitTestVisibleInChrome($wpfWindow.FindName($name),$true)
    }
} catch {}

$wpfWindow.FindName('MinimizeButton').Add_Click({ $wpfWindow.WindowState = [System.Windows.WindowState]::Minimized })
$wpfWindow.FindName('MaximizeButton').Add_Click({
    if ($wpfWindow.WindowState -eq [System.Windows.WindowState]::Maximized) { $wpfWindow.WindowState = [System.Windows.WindowState]::Normal }
    else { $wpfWindow.WindowState = [System.Windows.WindowState]::Maximized }
})
$wpfWindow.FindName('WindowCloseButton').Add_Click({ $wpfWindow.Close() })
$advancedToggle.Add_MouseEnter({ try { $advancedToggle.Background = [System.Windows.Media.Brushes]::Transparent; $advancedToggle.Background = [System.Windows.Media.BrushConverter]::new().ConvertFromString('#0A1C2D') } catch {} })
$advancedToggle.Add_MouseLeave({ try { $advancedToggle.Background = [System.Windows.Media.Brushes]::Transparent } catch {} })
$advancedToggle.Add_MouseLeftButtonDown({
    try {
        if ($advancedPanel.Visibility -eq [System.Windows.Visibility]::Visible) {
            $advancedPanel.Visibility = [System.Windows.Visibility]::Collapsed
            $advancedArrow.Text = [char]0xE70D
        }
        else {
            $advancedPanel.Visibility = [System.Windows.Visibility]::Visible
            $advancedArrow.Text = [char]0xE70E
        }
    } catch {}
})

# Drag/drop uses WPF events and then hands the file to the proven parser.
$dropHandler = {
    param($sender,$e)
    if ($script:KcmUiOperationActive) { return }
    try {
        if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
            $files = @($e.Data.GetData([System.Windows.DataFormats]::FileDrop))
            if ($files.Count -eq 1 -and [IO.Path]::GetExtension([string]$files[0]).ToLowerInvariant() -eq '.conf') {
                [void](Load-WireGuardConfigPath -Path ([string]$files[0]) -RequireConfExtension)
            }
        }
    } catch {
        [System.Windows.MessageBox]::Show("Не удалось обработать файл:`r`n$($_.Exception.Message)",$AppName) | Out-Null
    }
}
$dragOverHandler = {
    param($sender,$e)
    $e.Effects = [System.Windows.DragDropEffects]::None
    try {
        if ($e.Data.GetDataPresent([System.Windows.DataFormats]::FileDrop)) {
            $files = @($e.Data.GetData([System.Windows.DataFormats]::FileDrop))
            if ($files.Count -eq 1 -and [IO.Path]::GetExtension([string]$files[0]).ToLowerInvariant() -eq '.conf') { $e.Effects = [System.Windows.DragDropEffects]::Copy }
        }
    } catch {}
    $e.Handled = $true
}
$dropZone.Add_Drop($dropHandler); $dropZone.Add_DragOver($dragOverHandler)
$wireGuardPreviewBox.AllowDrop = $true; $wireGuardPreviewBox.Add_Drop($dropHandler); $wireGuardPreviewBox.Add_DragOver($dragOverHandler)

$wireGuardRefreshButton.Add_Click({ Invoke-KcmUiOperation { Refresh-WireGuardInterfaces } })
$wireGuardBrowseButton.Add_Click({ if (-not $script:KcmUiOperationActive) { Select-WireGuardConfigFile } })
$wireGuardBaselineButton.Add_Click({ Invoke-KcmUiOperation { Save-LoadedWireGuardAsBaseline } })
$wireGuardApplyButton.Add_Click({ Invoke-KcmUiOperation { Start-WireGuardConfigUpdate } })
$wireGuardRollbackButton.Add_Click({ Invoke-KcmUiOperation { Start-WireGuardLastUpdateRollback } })
$wireGuardRestoreButton.Add_Click({ Invoke-KcmUiOperation { Select-AndRestoreStartupBackup } })
$wireGuardInterfaceCombo.Add_SelectionChanged({
    Update-WireGuardUiState
    if ($script:KcmUiOperationActive) { return }
    if ($autoPollCheck.IsChecked) { Request-KcmStatusRefresh }
    else { $wireGuardStatusLabel.Text = 'Для проверки состояния нажмите «Обновить список».' }
})
$credentialButton.Add_Click({ Invoke-KcmUiOperation { Show-KeeneticCredentialDialog } })
$wireGuardBackupButton.Add_Click({
    if (-not (Test-Path -LiteralPath $WireGuardBackupDir)) { New-Item -ItemType Directory -Path $WireGuardBackupDir -Force | Out-Null }
    Start-Process explorer.exe -ArgumentList ('"{0}"' -f $WireGuardBackupDir)
})
$routeManagerButton.Add_Click({
    try { Invoke-KcmUiOperation { Show-RouteManager } }
    catch {
        try { Write-Log ("Routes UI error: {0}" -f $_.Exception.ToString()) } catch {}
        [System.Windows.MessageBox]::Show(("Не удалось открыть менеджер маршрутов:`r`n{0}" -f $_.Exception.Message),$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error) | Out-Null
    }
})
try {
    $wpfWindow.Dispatcher.Add_UnhandledException({
        param($sender,$eventArgs)
        try { Write-Log ("WPF UI unhandled error: {0}" -f $eventArgs.Exception.ToString()) } catch {}
        try { [System.Windows.MessageBox]::Show(("Ошибка интерфейса:`r`n{0}" -f $eventArgs.Exception.Message),$AppName,[System.Windows.MessageBoxButton]::OK,[System.Windows.MessageBoxImage]::Error) | Out-Null } catch {}
        $eventArgs.Handled = $true
    })
} catch {}
$logButton.Add_Click({
    if (-not (Test-Path -LiteralPath $LogPath)) { New-Item -ItemType File -Path $LogPath -Force | Out-Null }
    Start-Process notepad.exe -ArgumentList ('"{0}"' -f $LogPath)
})

$dispatcherTimer = [System.Windows.Threading.DispatcherTimer]::new()
$dispatcherTimer.Interval = [TimeSpan]::FromSeconds(1)
$dispatcherTimer.Add_Tick({
    if (-not $autoPollCheck.IsChecked -or $script:KcmUiOperationActive -or $script:Busy -or $script:RouteManagerActive) { return }
    if ($wireGuardInterfaceCombo.Items.Count -eq 0) { return }
    if ($null -eq $script:StatusWorkerProcess -or $script:StatusWorkerProcess.HasExited) {
        Start-KcmStatusWorker
        return
    }
    Update-WireGuardRuntimeStatusFromWorker
})
$autoPollCheck.Add_Checked({
    $script:StatusWorkerRetryAt = [datetime]::MinValue
    $dispatcherTimer.Start()
    if ($wireGuardInterfaceCombo.Items.Count -eq 0) {
        $wireGuardStatusLabel.Text = 'Для начала опроса нажмите «Обновить список».'
    }
})
$autoPollCheck.Add_Unchecked({
    $dispatcherTimer.Stop()
    Stop-KcmStatusWorker
    $wireGuardStatusLabel.Text = 'Фоновый опрос выключен. Для проверки состояния нажмите «Обновить список».'
})

Write-Log 'Keenetic Config Manager v2.1.0 WPF запущен.'
if (-not (Test-Path -LiteralPath $CredentialPath)) { $wireGuardStatusLabel.Text = 'Нажмите «Доступ Keenetic» и сохраните адрес роутера, логин и пароль.' }
else { Initialize-WireGuardInterfacesQuiet }
Update-WireGuardUiState

$wpfWindow.Add_Closed({
    try { $dispatcherTimer.Stop() } catch {}
    try { Stop-KcmStatusWorker } catch {}
    try { Close-KeeneticSession } catch {}
    try { if ($mutex) { $mutex.ReleaseMutex() | Out-Null; $mutex.Dispose() } } catch {}
})

[void]$wpfWindow.ShowDialog()
