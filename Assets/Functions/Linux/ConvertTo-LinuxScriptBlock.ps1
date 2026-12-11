# Linux support: Windows-style paths in the shared scripts.
#
# The scripts build paths as "$Folder\File" or '.\Temp\Thing'. PowerShell cmdlets accept that on
# Linux, but .NET calls and external programs (hst.imager, 7z, ...) do not. Rather than change
# every upstream file, which would also change Windows behaviour (HST Imager on Windows needs
# "\disk2\mbr\1"), the scripts are adjusted in memory when Linux loads them: inside string
# literals a backslash becomes a forward slash. Regular expressions, wildcard patterns kept as
# regex, here-strings (embedded C# code) and comments are left untouched.

$Script:LinuxRegexOperators = @(
    'Match', 'Imatch', 'Cmatch', 'NotMatch', 'Inotmatch', 'Cnotmatch',
    'Replace', 'Ireplace', 'Creplace',
    'Split', 'Isplit', 'Csplit'
)

function Test-LinuxPathStringExcluded {
    param ($Ast)

    $node = $Ast
    while ($node.Parent) {
        $parent = $node.Parent

        if ($parent -is [System.Management.Automation.Language.BinaryExpressionAst]) {
            if (($Script:LinuxRegexOperators -contains $parent.Operator.ToString()) -and ($parent.Right -eq $node -or $parent.Right.Extent.StartOffset -le $node.Extent.StartOffset -and $parent.Right.Extent.EndOffset -ge $node.Extent.EndOffset)) {
                return $true
            }
        }
        if ($parent -is [System.Management.Automation.Language.UnaryExpressionAst]) {
            if ($parent.TokenKind.ToString() -match 'Split') { return $true }
        }
        if ($parent -is [System.Management.Automation.Language.InvokeMemberExpressionAst]) {
            $target = $parent.Expression
            if ($target -is [System.Management.Automation.Language.TypeExpressionAst] -and $target.TypeName.FullName -match '^(System\.Text\.RegularExpressions\.)?Regex$') {
                return $true
            }
        }
        if ($parent -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
            $parent.Member.Extent.Text -eq 'Replace' -and @($parent.Arguments) -contains $node) {
            # e.g. $DosType.Replace("\","") on "PFS\3": not a path
            return $true
        }
        if ($parent -is [System.Management.Automation.Language.ConvertExpressionAst]) {
            if ($parent.Type.TypeName.FullName -match '^(System\.Text\.RegularExpressions\.)?Regex$') { return $true }
        }
        if ($parent -is [System.Management.Automation.Language.SwitchStatementAst]) {
            if ($parent.Flags.ToString() -match 'Regex') { return $true }
        }
        if ($parent -is [System.Management.Automation.Language.AttributeAst]) {
            return $true
        }
        if ($parent -is [System.Management.Automation.Language.CommandAst]) {
            $name = $parent.GetCommandName()
            if ($name -in @('Select-String', 'Add-Type')) { return $true }
            break
        }
        if ($parent -is [System.Management.Automation.Language.CommandParameterAst]) {
            if ($parent.ParameterName -in @('Pattern', 'TypeDefinition', 'MemberDefinition')) { return $true }
        }
        $node = $parent
    }
    return $false
}

function Get-LinuxPathOffsets {
    # Offsets (in the file text) of the backslashes that are path separators in string literals.
    param ($ScriptAst)

    $offsets = [System.Collections.Generic.HashSet[int]]::new()

    $strings = $ScriptAst.FindAll({
        param($a)
        ($a -is [System.Management.Automation.Language.StringConstantExpressionAst] -or
         $a -is [System.Management.Automation.Language.ExpandableStringExpressionAst])
    }, $true)

    foreach ($s in $strings) {
        if ($s.StringConstantType.ToString() -match 'HereString') { continue }
        $text = $s.Extent.Text
        if (-not $text.Contains('\')) { continue }
        if (Test-LinuxPathStringExcluded -Ast $s) { continue }

        $start = $s.Extent.StartOffset
        # Code inside an expandable string ($(...), $var) is not literal text; strings nested in
        # that code are visited on their own.
        $skip = @()
        if ($s -is [System.Management.Automation.Language.ExpandableStringExpressionAst]) {
            $skip = @($s.NestedExpressions | ForEach-Object { , @(($_.Extent.StartOffset - $start), ($_.Extent.EndOffset - $start)) })
        }
        for ($i = 0; $i -lt $text.Length; $i++) {
            if ($text[$i] -ne '\') { continue }
            $inCode = $false
            foreach ($range in $skip) { if ($i -ge $range[0] -and $i -lt $range[1]) { $inCode = $true; break } }
            if (-not $inCode) { $null = $offsets.Add($start + $i) }
        }
    }
    return , $offsets
}

function ConvertTo-LinuxScriptText {
    param ([string]$Path)

    $tokens = $null; $errors = $null
    $ast = [System.Management.Automation.Language.Parser]::ParseFile($Path, [ref]$tokens, [ref]$errors)
    $text = $ast.Extent.Text
    if ($errors.Count) { return $text }

    # Every edit is one character for one character, so offsets never shift.
    $chars = $text.ToCharArray()
    foreach ($o in (Get-LinuxPathOffsets -ScriptAst $ast)) { $chars[$o] = '/' }
    $text = [string]::new($chars)

    # File names ignore letter case on Windows and AmigaOS: [System.IO.File]::X(...) and
    # [System.IO.Directory]::X(...) go through versions that match files regardless of case
    # (Linux/AvaloniaHost/CaseIO.cs). Applied from the end so earlier offsets stay valid.
    $replacements = @{
        'System.IO.File'      = '[Emu68Imager.AvaloniaHost.CaseFile]'
        'System.IO.Directory' = '[Emu68Imager.AvaloniaHost.CaseDirectory]'
    }
    $types = $ast.FindAll({
        param($a)
        $a -is [System.Management.Automation.Language.TypeExpressionAst] -and
        $a.Parent -is [System.Management.Automation.Language.InvokeMemberExpressionAst] -and
        $a.Parent.Static -and $a.Parent.Expression -eq $a -and
        $replacements.ContainsKey(($a.TypeName.FullName -replace '^System\.IO\.', 'System.IO.')) -and
        $a.TypeName.FullName -match '^System\.IO\.(File|Directory)$'
    }, $true) | Sort-Object { $_.Extent.StartOffset } -Descending
    foreach ($t in $types) {
        $text = $text.Remove($t.Extent.StartOffset, $t.Extent.Text.Length).Insert($t.Extent.StartOffset, $replacements[$t.TypeName.FullName])
    }
    return $text
}

function ConvertTo-LinuxScriptBlock {
    # Used by Script/Main.ps1 and Get-XAML on Linux in place of ". $File".
    param ([string]$Path)

    if ($Path -match '[\\/]CSharp[\\/]' -or $Path -match '[\\/]Functions[\\/]Linux[\\/]') {
        return [scriptblock]::Create([System.IO.File]::ReadAllText($Path))
    }
    return [scriptblock]::Create((ConvertTo-LinuxScriptText -Path $Path))
}
