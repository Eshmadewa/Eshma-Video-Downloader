using System;
using System.IO;
using System.Reflection;
using System.Runtime.InteropServices;
using System.Management.Automation;
using System.Management.Automation.Runspaces;
using System.Threading;
using System.Windows.Forms;

[assembly: AssemblyTitle("Eshma Video Downloader")]
[assembly: AssemblyProduct("Eshma Video Downloader")]
[assembly: AssemblyCompany("Eshmadewa")]
[assembly: AssemblyVersion("4.0.4.0")]
[assembly: AssemblyFileVersion("4.0.4.0")]
[assembly: AssemblyInformationalVersion("4.0.4")]

internal static class EshmaHost
{
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)]
    private static extern int SetCurrentProcessExplicitAppUserModelID(string appId);

    [STAThread]
    private static int Main()
    {
        try
        {
            SetCurrentProcessExplicitAppUserModelID("Eshmadewa.EshmaVideoDownloader");
            using (Runspace runspace = RunspaceFactory.CreateRunspace())
            {
                runspace.ApartmentState = ApartmentState.STA;
                runspace.ThreadOptions = PSThreadOptions.UseCurrentThread;
                runspace.Open();
                using (PowerShell shell = PowerShell.Create())
                {
                    shell.Runspace = runspace;
                    // Set only this process's policy, matching the original VBS launcher.
                    shell.AddCommand("Set-ExecutionPolicy").AddParameter("Scope", "Process")
                        .AddParameter("ExecutionPolicy", "Bypass").AddParameter("Force").Invoke();
                    shell.Commands.Clear();
                    shell.AddCommand(Path.Combine(AppDomain.CurrentDomain.BaseDirectory, "EshmaDownloader.ps1"));
                    shell.Invoke();
                    if (shell.HadErrors) return 1;
                }
            }
            return 0;
        }
        catch (Exception error)
        {
            MessageBox.Show("Не удалось запустить приложение: " + error.Message,
                "Eshma Video Downloader", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }
}
