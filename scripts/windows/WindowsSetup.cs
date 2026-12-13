using System;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Reflection;
using System.Security.Cryptography;
using System.Windows.Forms;

[assembly: AssemblyTitle("StudyFlow Setup")]
[assembly: AssemblyProduct("StudyFlow")]
[assembly: AssemblyVersion("0.10.0.10001")]
[assembly: AssemblyFileVersion("0.10.0.10001")]

internal static class Setup
{
    [STAThread]
    private static int Main(string[] args)
    {
        bool quiet = args.Length == 1 && args[0] == "/quiet";
        if (!quiet && args.Length != 0) return 2;
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        string programs = Path.Combine(local, "Programs");
        string target = Path.Combine(programs, "StudyFlow");
        if (!quiet && MessageBox.Show(
            "安装或升级学序 0.10.0？已有学业数据会保留，旧程序目录会留作回退。",
            "学序安装", MessageBoxButtons.OKCancel, MessageBoxIcon.Question) != DialogResult.OK)
            return 0;

        string suffix = Guid.NewGuid().ToString("N");
        string stage = Path.Combine(programs, "StudyFlow.deploy-" + suffix);
        string rollback = Path.Combine(programs, "StudyFlow.previous-" + suffix);
        try
        {
            RequireClosed();
            Directory.CreateDirectory(programs);
            CheckDirectory(programs);
            CheckDirectory(target);
            if (Directory.Exists(target) && !File.Exists(Path.Combine(target, "studyflow.exe")))
                throw new IOException("目标目录存在其他内容，安装已停止。");
            ExtractBundle(stage);
            if (!File.Exists(Path.Combine(stage, "studyflow.exe")) ||
                !File.Exists(Path.Combine(stage, "data", "app.so")))
                throw new IOException("安装包缺少应用文件。");
            RequireClosed();
            if (Directory.Exists(target)) Directory.Move(target, rollback);
            try
            {
                Directory.Move(stage, target);
            }
            catch
            {
                if (!Directory.Exists(target) && Directory.Exists(rollback))
                    Directory.Move(rollback, target);
                throw;
            }
            if (!quiet)
                MessageBox.Show("学序安装完成。你可继续使用原有快捷方式，或从安装目录启动。",
                    "学序安装", MessageBoxButtons.OK, MessageBoxIcon.Information);
            return 0;
        }
        catch (Exception error)
        {
            if (!quiet) MessageBox.Show(error.Message, "学序安装", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static void RequireClosed()
    {
        foreach (Process process in Process.GetProcessesByName("studyflow"))
            using (process)
                throw new InvalidOperationException("请从旧版托盘完全退出学序后再安装。");
    }

    private static void CheckDirectory(string directory)
    {
        if (Directory.Exists(directory) &&
            (File.GetAttributes(directory) & FileAttributes.ReparsePoint) != 0)
            throw new IOException("安装目录不能是目录链接。");
    }

    private static void ExtractBundle(string stage)
    {
        Assembly assembly = Assembly.GetExecutingAssembly();
        using (Stream bundle = assembly.GetManifestResourceStream("StudyFlowBundle.zip"))
        using (Stream manifest = assembly.GetManifestResourceStream("BundleHash.txt"))
        using (StreamReader hashText = new StreamReader(manifest))
        using (SHA256 hash = SHA256.Create())
        {
            string actual = BitConverter.ToString(hash.ComputeHash(bundle)).Replace("-", "");
            if (!String.Equals(actual, hashText.ReadToEnd().Trim(), StringComparison.OrdinalIgnoreCase))
                throw new IOException("安装内容校验失败。");
            bundle.Position = 0;
            using (ZipArchive archive = new ZipArchive(bundle, ZipArchiveMode.Read))
                archive.ExtractToDirectory(stage);
        }
    }
}
