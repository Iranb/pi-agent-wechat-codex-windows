$ErrorActionPreference = 'Stop'

$secretPath = 'F:\PiAgent\data\secrets\local-codex-token.dpapi'
$encrypted = (Get-Content -Raw -LiteralPath $secretPath).Trim()

# The service installer migrates this secret to machine-scoped DPAPI so the
# LocalSystem service and the interactive Administrator account can both read
# it. Keep the legacy SecureString fallback for a safe first install/rollback.
try {
    Add-Type -AssemblyName System.Security
    $cipherBytes = [Convert]::FromBase64String($encrypted)
    $plainBytes = [Security.Cryptography.ProtectedData]::Unprotect(
        $cipherBytes,
        $null,
        [Security.Cryptography.DataProtectionScope]::LocalMachine
    )
    try {
        [Text.Encoding]::UTF8.GetString($plainBytes)
    }
    finally {
        [Array]::Clear($plainBytes, 0, $plainBytes.Length)
    }
}
catch {
    $secure = ConvertTo-SecureString -String $encrypted
    $pointer = [Runtime.InteropServices.Marshal]::SecureStringToBSTR($secure)
    try {
        [Runtime.InteropServices.Marshal]::PtrToStringBSTR($pointer)
    }
    finally {
        [Runtime.InteropServices.Marshal]::ZeroFreeBSTR($pointer)
    }
}
