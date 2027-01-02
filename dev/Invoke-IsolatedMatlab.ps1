# Copyright (C) 2026-2027 Nobuto Kaitoh
# SPDX-License-Identifier: GPL-3.0-or-later
# This file is part of yamada. See LICENSE for the license text.

<#
.SYNOPSIS
Run one MATLAB batch on a new, inactive Windows desktop.
.DESCRIPTION
Use the current directory and the selected MATLAB executable. Wait for
MATLAB, preserve its exit code and keep the transcript for diagnostics.
#>
[CmdletBinding()]
param(
    [Parameter(Mandatory)][string] $Batch,
    [string] $Matlab = 'matlab.exe',
    [string] $LogFile = (Join-Path ([IO.Path]::GetTempPath()) "yamada-$([guid]::NewGuid()).log")
)

$ErrorActionPreference = 'Stop'
$exe = (Get-Command -Name $Matlab -CommandType Application | Select-Object -First 1).Source
$log = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($LogFile)

# Load the Win32 bindings once per PowerShell session.
if (-not ('Yamada.BatchDesktop' -as [type])) {
    Add-Type -TypeDefinition @"
using System;
using System.ComponentModel;
using System.Runtime.InteropServices;
using System.Text;

namespace Yamada {
    public static class BatchDesktop {
        [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
        struct StartupInfo {
            public int size;
            public string reserved, desktop, title;
            public int x, y, width, height, columns, rows, fill, flags;
            public short show, reservedSize;
            public IntPtr reservedData, input, output, error;
        }

        [StructLayout(LayoutKind.Sequential)]
        struct ProcessInfo {
            public IntPtr process, thread;
            public int processId, threadId;
        }

        [DllImport("user32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern IntPtr CreateDesktop(string name, IntPtr device, IntPtr mode,
            int flags, int access, IntPtr security);
        [DllImport("user32.dll")]
        static extern bool CloseDesktop(IntPtr desktop);
        [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
        static extern bool CreateProcess(string exe, StringBuilder command, IntPtr processSecurity,
            IntPtr threadSecurity, bool inherit, int flags, IntPtr environment, string directory,
            ref StartupInfo startup, out ProcessInfo info);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern uint WaitForSingleObject(IntPtr handle, uint milliseconds);
        [DllImport("kernel32.dll", SetLastError = true)]
        static extern bool GetExitCodeProcess(IntPtr process, out int code);
        [DllImport("kernel32.dll")]
        static extern bool CloseHandle(IntPtr handle);

        public static int Run(string exe, string command, string directory) {
            string name = "Yamada-" + Guid.NewGuid().ToString("N");
            const int desktopCreateWindow = 0x0002;
            IntPtr desktop = CreateDesktop(name, IntPtr.Zero, IntPtr.Zero, 0,
                desktopCreateWindow, IntPtr.Zero);
            if (desktop == IntPtr.Zero) throw new Win32Exception();

            ProcessInfo info = new ProcessInfo();
            try {
                // Only assign the child desktop. Never switch the input desktop.
                StartupInfo startup = new StartupInfo();
                startup.size = Marshal.SizeOf(startup);
                startup.desktop = @"WinSta0\" + name;
                if (!CreateProcess(exe, new StringBuilder(command), IntPtr.Zero, IntPtr.Zero,
                    false, 0, IntPtr.Zero, directory, ref startup, out info))
                    throw new Win32Exception();

                // MATLAB -wait keeps the launcher alive until the batch finishes.
                if (WaitForSingleObject(info.process, uint.MaxValue) != 0)
                    throw new Win32Exception();
                int code;
                if (!GetExitCodeProcess(info.process, out code)) throw new Win32Exception();
                return code;
            } finally {
                if (info.thread != IntPtr.Zero) CloseHandle(info.thread);
                if (info.process != IntPtr.Zero) CloseHandle(info.process);
                CloseDesktop(desktop);
            }
        }
    }
}
"@
}

# Keep MATLAB literals intact across Windows and MATLAB argument parsing.
# A unique variable prevents nested runs from reusing another batch.
$key = 'YAMADA_BATCH_' + [guid]::NewGuid().ToString('N')
$command = '"{0}" -wait -logfile "{1}" -batch "eval(getenv(''{2}''))"' -f $exe, $log, $key
Write-Host "MATLAB log: $log"
try {
    [Environment]::SetEnvironmentVariable($key, $Batch)
    $code = [Yamada.BatchDesktop]::Run($exe, $command, $PWD.ProviderPath)
} finally {
    [Environment]::SetEnvironmentVariable($key, $null)
}
exit $code
