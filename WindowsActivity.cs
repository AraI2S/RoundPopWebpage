using System;
using System.Runtime.InteropServices;
using System.Text;

namespace RoundCheckWebpage {
    public sealed class ActivitySample {
        public string State { get; internal set; }
        public long IdleMs { get; internal set; }
        public bool Active { get { return State == "Active"; } }
    }
    public sealed class WindowsActivity {
        [StructLayout(LayoutKind.Sequential)] private struct LASTINPUTINFO { public uint Size, Time; }
        [DllImport("user32.dll", SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetLastInputInfo(ref LASTINPUTINFO info);
        [DllImport("kernel32.dll")] private static extern ulong GetTickCount64();
        [DllImport("kernel32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool QueryUnbiasedInterruptTime(out ulong time);
        [DllImport("user32.dll", SetLastError=true)]
        private static extern IntPtr OpenInputDesktop(uint flags, [MarshalAs(UnmanagedType.Bool)] bool inherit, uint access);
        [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool CloseDesktop(IntPtr desktop);
        [DllImport("user32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool GetUserObjectInformationW(IntPtr handle, int index, StringBuilder buffer, uint length, out uint needed);
        [DllImport("wtsapi32.dll", CharSet=CharSet.Unicode, ExactSpelling=true, SetLastError=true)] [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool WTSQuerySessionInformationW(IntPtr server, int session, int infoClass, out IntPtr buffer, out int bytes);
        [DllImport("wtsapi32.dll")] private static extern void WTSFreeMemory(IntPtr buffer);
        private readonly ActivityTracker tracker = new ActivityTracker();
        public static long NowMs() { return (long)GetTickCount64(); }
        private static bool IsInteractiveDesktop() {
            IntPtr buffer = IntPtr.Zero; int bytes;
            try {
                // WTS_CURRENT_SESSION=-1, WTSConnectState=8, WTSActive=0.
                if (!WTSQuerySessionInformationW(IntPtr.Zero, -1, 8, out buffer, out bytes) ||
                    buffer == IntPtr.Zero || bytes < 4 || Marshal.ReadInt32(buffer) != 0) return false;
            } finally { if (buffer != IntPtr.Zero) WTSFreeMemory(buffer); }
            // Default is the normal user desktop. Winlogon/UAC/other secure desktops fail closed.
            IntPtr desktop = OpenInputDesktop(0, false, 0x0001); // DESKTOP_READOBJECTS
            if (desktop == IntPtr.Zero) return false;
            try {
                var name = new StringBuilder(256); uint needed;
                return GetUserObjectInformationW(desktop, 2, name, (uint)(name.Capacity * 2), out needed) &&
                    String.Equals(name.ToString(), "Default", StringComparison.OrdinalIgnoreCase);
            } finally { CloseDesktop(desktop); }
        }
        public ActivitySample Sample(int idleMinutes) {
            var info = new LASTINPUTINFO { Size = (uint)Marshal.SizeOf(typeof(LASTINPUTINFO)), Time = 0 };
            ulong awake;
            if (!GetLastInputInfo(ref info) || !QueryUnbiasedInterruptTime(out awake))
                return new ActivitySample { State = "Unknown", IdleMs = -1 };
            long now = NowMs();
            bool active = tracker.Observe(now, (long)(awake / 10000UL), info.Time, idleMinutes);
            bool desktop = IsInteractiveDesktop();
            return new ActivitySample { State = !desktop ? "Locked" : active ? "Active" : "Idle", IdleMs = tracker.IdleMs };
        }
    }
}
