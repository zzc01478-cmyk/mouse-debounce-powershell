<#
.SYNOPSIS
Filters very fast repeated mouse clicks on Windows.

.DESCRIPTION
MouseDebounce.ps1 installs a low-level mouse hook and suppresses repeated
button-down events that arrive within the configured debounce window. It is
intended as a small software workaround for mouse switch bounce.

The script does not connect to the network and does not log mouse coordinates,
window titles, process names, or telemetry.

.PARAMETER DebounceMs
Milliseconds below which repeated clicks are treated as bounce.

.PARAMETER Button
Mouse button names to filter. Use Left, Right, Middle, XButton1, XButton2, or All.

.PARAMETER DryRun
Count would-be suppressed clicks without blocking them.

.PARAMETER Quiet
Suppress startup and shutdown status messages.

.EXAMPLE
.\MouseDebounce.ps1 -DebounceMs 100 -Button Left

.EXAMPLE
.\MouseDebounce.ps1 -Button Left,Right -DryRun
#>

[CmdletBinding()]
param(
    [ValidateRange(1, 1000)]
    [int] $DebounceMs = 80,

    [ValidateSet('Left', 'Right', 'Middle', 'XButton1', 'XButton2', 'All')]
    [string[]] $Button = @('Left'),

    [switch] $DryRun,

    [switch] $Quiet
)

if (-not $IsWindows -and $PSVersionTable.PSEdition -eq 'Core') {
    throw 'MouseDebounce.ps1 only works on Windows.'
}

$buttonMask = 0
foreach ($item in $Button) {
    switch ($item) {
        'Left'     { $buttonMask = $buttonMask -bor 1 }
        'Right'    { $buttonMask = $buttonMask -bor 2 }
        'Middle'   { $buttonMask = $buttonMask -bor 4 }
        'XButton1' { $buttonMask = $buttonMask -bor 8 }
        'XButton2' { $buttonMask = $buttonMask -bor 16 }
        'All'      { $buttonMask = 31 }
    }
}

$source = @'
using System;
using System.Collections.Generic;
using System.ComponentModel;
using System.Diagnostics;
using System.Runtime.InteropServices;

namespace MouseDebounce
{
    public static class Runner
    {
        private const int WH_MOUSE_LL = 14;
        private const int WM_QUIT = 0x0012;

        private const int WM_LBUTTONDOWN = 0x0201;
        private const int WM_LBUTTONUP = 0x0202;
        private const int WM_LBUTTONDBLCLK = 0x0203;
        private const int WM_RBUTTONDOWN = 0x0204;
        private const int WM_RBUTTONUP = 0x0205;
        private const int WM_RBUTTONDBLCLK = 0x0206;
        private const int WM_MBUTTONDOWN = 0x0207;
        private const int WM_MBUTTONUP = 0x0208;
        private const int WM_MBUTTONDBLCLK = 0x0209;
        private const int WM_XBUTTONDOWN = 0x020B;
        private const int WM_XBUTTONUP = 0x020C;
        private const int WM_XBUTTONDBLCLK = 0x020D;

        private const int ButtonLeft = 1;
        private const int ButtonRight = 2;
        private const int ButtonMiddle = 4;
        private const int ButtonX1 = 8;
        private const int ButtonX2 = 16;

        private static LowLevelMouseProc _callback = HookCallback;
        private static IntPtr _hookId = IntPtr.Zero;
        private static uint _messageThreadId;
        private static int _debounceMs;
        private static int _buttonMask;
        private static bool _dryRun;
        private static bool _quiet;
        private static long _suppressedEvents;
        private static Dictionary<int, long> _lastDownTicks = new Dictionary<int, long>();
        private static Dictionary<int, bool> _dropNextUp = new Dictionary<int, bool>();

        public static void Run(int debounceMs, int buttonMask, bool dryRun, bool quiet)
        {
            _debounceMs = debounceMs;
            _buttonMask = buttonMask;
            _dryRun = dryRun;
            _quiet = quiet;
            _messageThreadId = GetCurrentThreadId();

            ConsoleCancelEventHandler cancelHandler = delegate(object sender, ConsoleCancelEventArgs args)
            {
                args.Cancel = true;
                PostThreadMessage(_messageThreadId, WM_QUIT, UIntPtr.Zero, IntPtr.Zero);
            };

            Console.CancelKeyPress += cancelHandler;

            try
            {
                _hookId = SetWindowsHookEx(WH_MOUSE_LL, _callback, GetModuleHandle(null), 0);
                if (_hookId == IntPtr.Zero)
                {
                    throw new Win32Exception(Marshal.GetLastWin32Error());
                }

                if (!_quiet)
                {
                    Console.WriteLine("MouseDebounce is running. Press Ctrl+C to stop.");
                    Console.WriteLine("DebounceMs={0}; ButtonMask={1}; DryRun={2}", _debounceMs, _buttonMask, _dryRun);
                }

                MSG msg;
                while (GetMessage(out msg, IntPtr.Zero, 0, 0) > 0)
                {
                    TranslateMessage(ref msg);
                    DispatchMessage(ref msg);
                }
            }
            finally
            {
                if (_hookId != IntPtr.Zero)
                {
                    UnhookWindowsHookEx(_hookId);
                    _hookId = IntPtr.Zero;
                }

                Console.CancelKeyPress -= cancelHandler;

                if (!_quiet)
                {
                    string verb = _dryRun ? "would have suppressed" : "suppressed";
                    Console.WriteLine("MouseDebounce stopped; {0} {1} mouse events.", verb, _suppressedEvents);
                }
            }
        }

        private static IntPtr HookCallback(int nCode, IntPtr wParam, IntPtr lParam)
        {
            if (nCode >= 0)
            {
                int message = wParam.ToInt32();
                MSLLHOOKSTRUCT data = (MSLLHOOKSTRUCT)Marshal.PtrToStructure(lParam, typeof(MSLLHOOKSTRUCT));
                int button = ButtonFromMessage(message, data.mouseData);

                if (button != 0 && (_buttonMask & button) != 0 && ShouldSuppress(message, button))
                {
                    _suppressedEvents++;
                    if (!_dryRun)
                    {
                        return new IntPtr(1);
                    }
                }
            }

            return CallNextHookEx(_hookId, nCode, wParam, lParam);
        }

        private static bool ShouldSuppress(int message, int button)
        {
            if (IsDownMessage(message))
            {
                long now = Stopwatch.GetTimestamp();
                long last;

                if (_lastDownTicks.TryGetValue(button, out last))
                {
                    double elapsedMs = ((double)(now - last) * 1000.0) / Stopwatch.Frequency;
                    if (elapsedMs >= 0 && elapsedMs < _debounceMs)
                    {
                        _dropNextUp[button] = true;
                        return true;
                    }
                }

                _lastDownTicks[button] = now;
                _dropNextUp[button] = false;
                return false;
            }

            if (IsUpMessage(message))
            {
                bool drop;
                if (_dropNextUp.TryGetValue(button, out drop) && drop)
                {
                    _dropNextUp[button] = false;
                    return true;
                }
            }

            return false;
        }

        private static bool IsDownMessage(int message)
        {
            return message == WM_LBUTTONDOWN ||
                   message == WM_LBUTTONDBLCLK ||
                   message == WM_RBUTTONDOWN ||
                   message == WM_RBUTTONDBLCLK ||
                   message == WM_MBUTTONDOWN ||
                   message == WM_MBUTTONDBLCLK ||
                   message == WM_XBUTTONDOWN ||
                   message == WM_XBUTTONDBLCLK;
        }

        private static bool IsUpMessage(int message)
        {
            return message == WM_LBUTTONUP ||
                   message == WM_RBUTTONUP ||
                   message == WM_MBUTTONUP ||
                   message == WM_XBUTTONUP;
        }

        private static int ButtonFromMessage(int message, uint mouseData)
        {
            switch (message)
            {
                case WM_LBUTTONDOWN:
                case WM_LBUTTONUP:
                case WM_LBUTTONDBLCLK:
                    return ButtonLeft;
                case WM_RBUTTONDOWN:
                case WM_RBUTTONUP:
                case WM_RBUTTONDBLCLK:
                    return ButtonRight;
                case WM_MBUTTONDOWN:
                case WM_MBUTTONUP:
                case WM_MBUTTONDBLCLK:
                    return ButtonMiddle;
                case WM_XBUTTONDOWN:
                case WM_XBUTTONUP:
                case WM_XBUTTONDBLCLK:
                    uint xButton = (mouseData >> 16) & 0xffff;
                    if (xButton == 1)
                    {
                        return ButtonX1;
                    }
                    if (xButton == 2)
                    {
                        return ButtonX2;
                    }
                    return 0;
                default:
                    return 0;
            }
        }

        private delegate IntPtr LowLevelMouseProc(int nCode, IntPtr wParam, IntPtr lParam);

        [StructLayout(LayoutKind.Sequential)]
        private struct POINT
        {
            public int x;
            public int y;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MSLLHOOKSTRUCT
        {
            public POINT pt;
            public uint mouseData;
            public uint flags;
            public uint time;
            public IntPtr dwExtraInfo;
        }

        [StructLayout(LayoutKind.Sequential)]
        private struct MSG
        {
            public IntPtr hwnd;
            public uint message;
            public UIntPtr wParam;
            public IntPtr lParam;
            public uint time;
            public POINT pt;
        }

        [DllImport("user32.dll", SetLastError = true)]
        private static extern IntPtr SetWindowsHookEx(int idHook, LowLevelMouseProc lpfn, IntPtr hMod, uint dwThreadId);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool UnhookWindowsHookEx(IntPtr hhk);

        [DllImport("user32.dll")]
        private static extern IntPtr CallNextHookEx(IntPtr hhk, int nCode, IntPtr wParam, IntPtr lParam);

        [DllImport("user32.dll", SetLastError = true)]
        private static extern int GetMessage(out MSG lpMsg, IntPtr hWnd, uint wMsgFilterMin, uint wMsgFilterMax);

        [DllImport("user32.dll")]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool TranslateMessage(ref MSG lpMsg);

        [DllImport("user32.dll")]
        private static extern IntPtr DispatchMessage(ref MSG lpMsg);

        [DllImport("user32.dll", SetLastError = true)]
        [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool PostThreadMessage(uint idThread, int msg, UIntPtr wParam, IntPtr lParam);

        [DllImport("kernel32.dll")]
        private static extern uint GetCurrentThreadId();

        [DllImport("kernel32.dll", CharSet = CharSet.Auto, SetLastError = true)]
        private static extern IntPtr GetModuleHandle(string lpModuleName);
    }
}
'@

if (-not ('MouseDebounce.Runner' -as [type])) {
    Add-Type -TypeDefinition $source -Language CSharp
}

[MouseDebounce.Runner]::Run($DebounceMs, $buttonMask, [bool] $DryRun, [bool] $Quiet)
