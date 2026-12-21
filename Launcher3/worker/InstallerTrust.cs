using System.Runtime.InteropServices;
using System.Security.Cryptography.X509Certificates;

namespace Launcher3;

internal static class InstallerTrust
{
    // WinVerifyTrust checks the actual file and certificate chain, including timestamp.
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    sealed class TrustFile
    {
        public uint Size = (uint)Marshal.SizeOf<TrustFile>();
        public string Path = "";
        public IntPtr Handle, Subject;
    }
    [StructLayout(LayoutKind.Sequential)]
    sealed class TrustData
    {
        public uint Size = (uint)Marshal.SizeOf<TrustData>();
        public IntPtr Policy, Client;
        public uint UI = 2, Revocation, Choice = 1;
        public IntPtr File;
        public uint Action;
        public IntPtr State, Url;
        public uint Flags, Context;
        public IntPtr Signature;
    }
    [DefaultDllImportSearchPaths(DllImportSearchPath.System32)]
    [DllImport("wintrust.dll", ExactSpelling = true)]
    static extern int WinVerifyTrust(IntPtr hwnd, ref Guid action, [In, Out] TrustData data);

    internal static void RequirePublisher(string path, string publisher)
    {
        var action = new Guid("00aac56b-cd44-11d0-8cc2-00c04fc295ee");
        var file = new TrustFile { Path = path };
        var memory = Marshal.AllocHGlobal(Marshal.SizeOf<TrustFile>());
        try
        {
            Marshal.StructureToPtr(file, memory, false);
            if (WinVerifyTrust(new IntPtr(-1), ref action, new TrustData { File = memory }) != 0)
                throw new InvalidDataException($"The {publisher} file signature could not be verified.");
            using var signed = X509Certificate.CreateFromSignedFile(path);
            using var cert = new X509Certificate2(signed);
            if (!cert.GetNameInfo(X509NameType.SimpleName, false).Equals(publisher, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Unexpected installer publisher.");
        }
        finally { Marshal.DestroyStructure<TrustFile>(memory); Marshal.FreeHGlobal(memory); }
    }
}
