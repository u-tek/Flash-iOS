/*
 * SSHSetup.swift — the commands that let this iPhone in: paste one on the computer
 * instead of following steps. Each adds the phone's public key; the Windows one also
 * installs and starts the SSH server, then prints the user name and address to type in.
 * .github/workflows/windows-setup-test.yml runs the Windows one for real.
 */

import Foundation

enum SSHSetup {
    static func windows(key: String) -> String {
        windowsScript.replacingOccurrences(of: "IPHONE_KEY", with: key)
    }

    static func unix(key: String) -> String {
        "mkdir -p ~/.ssh && chmod 700 ~/.ssh && echo '\(key)' >> ~/.ssh/authorized_keys && chmod 600 ~/.ssh/authorized_keys"
    }

    private static let windowsScript = #"""
    # Paste this into PowerShell, opened as administrator
    Add-WindowsCapability -Online -Name OpenSSH.Server~~~~0.0.1.0 | Out-Null
    Start-Service sshd
    Set-Service sshd -StartupType Automatic
    $key = 'IPHONE_KEY'
    $admins = "$env:ProgramData\ssh\administrators_authorized_keys"
    Add-Content -Force -Path $admins -Value $key
    icacls.exe $admins /inheritance:r /grant "*S-1-5-32-544:F" /grant "*S-1-5-18:F" | Out-Null
    New-Item -Force -ItemType Directory "$env:USERPROFILE\.ssh" | Out-Null
    Add-Content -Force -Path "$env:USERPROFILE\.ssh\authorized_keys" -Value $key
    "User name: $env:USERNAME"
    "Address: " + ((Get-NetIPAddress -AddressFamily IPv4 -PrefixOrigin Dhcp -ErrorAction SilentlyContinue).IPAddress -join ", ")

    """#
}
