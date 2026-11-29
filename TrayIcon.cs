// Reusable Windows PowerShell 5.1 / .NET Framework tray image loader.
// The decoded file is never held open by the resident process.
using System;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.IO;
using System.Runtime.InteropServices;

namespace RoundCheckWebpage {
    public sealed class TrayIconSource {
        private readonly byte[] data;
        private readonly bool isIco;
        public string FileName { get; private set; }
        private const int MaxBytes = 32 * 1024 * 1024;
        private static readonly string[] Names = {
            "Icon.ico", "Icon.png", "Icon", "Icon.jpg", "Icon.jpeg",
            "Icon.bmp", "Icon.gif", "Icon.tiff", "Icon.tif"
        };
        private TrayIconSource(string name, byte[] bytes) {
            FileName = name;
            data = bytes;
            // Content detection also supports an extensionless image.
            isIco = data.Length >= 4 && data[0] == 0 && data[1] == 0 && data[2] == 1 && data[3] == 0;
        }
        public static TrayIconSource Read(string directory) {
            foreach (string name in Names) {
                string path = Path.Combine(directory, name);
                // Do not hide access/decoding errors by silently falling through.
                try {
                    using (FileStream stream = new FileStream(path, FileMode.Open, FileAccess.Read, FileShare.Read | FileShare.Delete)) {
                        if (stream.Length == 0 || stream.Length > MaxBytes)
                            throw new InvalidDataException("Icon file must contain 1 byte to 32 MiB: " + name);
                        byte[] bytes = new byte[(int)stream.Length];
                        int offset = 0;
                        while (offset < bytes.Length) {
                            int n = stream.Read(bytes, offset, bytes.Length - offset);
                            if (n == 0) throw new EndOfStreamException(name);
                            offset += n;
                        }
                        return new TrayIconSource(name, bytes);
                    }
                } catch (FileNotFoundException) { continue; }
            }
            return null;
        }
        [DllImport("user32.dll", CharSet=CharSet.Unicode)]
        private static extern IntPtr FindWindow(string className, string windowName);
        [DllImport("user32.dll")] private static extern uint GetDpiForWindow(IntPtr hwnd);
        [DllImport("user32.dll")] private static extern int GetSystemMetricsForDpi(int index, uint dpi);
        [DllImport("user32.dll")] private static extern int GetSystemMetrics(int index);
        [DllImport("user32.dll")] [return: MarshalAs(UnmanagedType.Bool)]
        private static extern bool DestroyIcon(IntPtr handle);
        public static int PreferredSize() {
            // The primary notification area is hosted by the Explorer taskbar.
            try {
                IntPtr taskbar = FindWindow("Shell_TrayWnd", null);
                if (taskbar != IntPtr.Zero) {
                    uint dpi = GetDpiForWindow(taskbar);
                    if (dpi != 0) {
                        int size = GetSystemMetricsForDpi(49, dpi); // SM_CXSMICON
                        if (size >= 16 && size <= 256) return size;
                    }
                }
            } catch (EntryPointNotFoundException) { }
            int fallback = GetSystemMetrics(49);
            return fallback >= 16 && fallback <= 256 ? fallback : 16;
        }
        public Icon CreateIcon(int size) {
            if (size < 16 || size > 256) throw new ArgumentOutOfRangeException("size");
            using (MemoryStream stream = new MemoryStream(data, false)) {
                if (isIco) {
                    // Choose the closest frame in a multi-resolution native icon.
                    using (Icon icon = new Icon(stream, size, size))
                        return (Icon)icon.Clone();
                }
                using (Image image = Image.FromStream(stream, false, true)) {
                    // GDI+ selects the first frame/page by default for GIF/TIFF.
                    if (image.Width > 8192 || image.Height > 8192 ||
                        (long)image.Width * image.Height > 33554432L)
                        throw new InvalidDataException("Icon image dimensions exceed the supported limit.");
                    using (Bitmap canvas = new Bitmap(size, size, PixelFormat.Format32bppArgb)) {
                        using (Graphics graphics = Graphics.FromImage(canvas))
                        using (ImageAttributes attributes = new ImageAttributes()) {
                            graphics.Clear(Color.Transparent);
                            graphics.CompositingMode = CompositingMode.SourceCopy;
                            graphics.InterpolationMode = InterpolationMode.HighQualityBicubic;
                            graphics.PixelOffsetMode = PixelOffsetMode.HighQuality;
                            attributes.SetWrapMode(WrapMode.TileFlipXY);
                            double scale = Math.Min((double)size / image.Width, (double)size / image.Height);
                            int w = Math.Max(1, Math.Min(size, (int)Math.Round(image.Width * scale)));
                            int h = Math.Max(1, Math.Min(size, (int)Math.Round(image.Height * scale)));
                            Rectangle rect = new Rectangle((size-w)/2, (size-h)/2, w, h);
                            graphics.DrawImage(image, rect, 0, 0, image.Width, image.Height, GraphicsUnit.Pixel, attributes);
                        }
                        // GetHicon creates a caller-owned HICON. FromHandle is a borrowed
                        // wrapper; clone before destroying the original native handle.
                        IntPtr handle = canvas.GetHicon();
                        if (handle == IntPtr.Zero) throw new InvalidOperationException("Unable to create tray icon.");
                        try {
                            using (Icon borrowed = Icon.FromHandle(handle))
                                return (Icon)borrowed.Clone();
                        } finally { DestroyIcon(handle); }
                    }
                }
            }
        }
    }
}
