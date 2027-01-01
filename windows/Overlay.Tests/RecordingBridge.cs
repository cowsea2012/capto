using System.Diagnostics;
using System.IO;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Interop;

// Only run on the isolated Windows runner. Use a disposable editor HWND and
// the actual packaged bridge. Never start an encoder or persist a desktop image.
static class RecordingBridge
{
    [DllImport("user32.dll")] static extern bool IsWindowVisible(nint hwnd);
    [DllImport("user32.dll", CharSet=CharSet.Unicode)] static extern nint FindWindow(string? className, string title);
    [DllImport("user32.dll")] static extern uint GetWindowThreadProcessId(nint hwnd, out uint pid);

    public static async Task Exercise(string executable)
    {
        if (Environment.GetEnvironmentVariable("GITHUB_ACTIONS") != "true")
            throw new InvalidOperationException("Isolated runner required");
        var window = new Window { Title="Recording test editor", Width=320, Height=240 };
        window.Show();
        var handle = new WindowInteropHelper(window).Handle;
        var start = new ProcessStartInfo(Path.GetFullPath(executable)) {
            UseShellExecute=false, RedirectStandardInput=true, RedirectStandardOutput=true,
            CreateNoWindow=true, Arguments=$"--bridge {handle} {Environment.ProcessId}"
        };
        using var child = Process.Start(start)!;
        var stream=child.StandardOutput.BaseStream;
        using var timeout = new CancellationTokenSource(TimeSpan.FromSeconds(30));
        async Task Expect(string expected)
        {
            var length = new byte[4];
            await stream.ReadExactlyAsync(length.AsMemory(0,1),timeout.Token);
            var name = new byte[length[0]];
            await stream.ReadExactlyAsync(name,timeout.Token);
            await stream.ReadExactlyAsync(length,timeout.Token);
            var count = BitConverter.ToInt32(length);
            if(count < 0 || count > 1024*1024) throw new Exception("Invalid event size");
            var data=new byte[count];
            await stream.ReadExactlyAsync(data,timeout.Token);
            string actual=System.Text.Encoding.UTF8.GetString(name);
            if(actual!=expected) throw new Exception($"Expected {expected}, received {actual}: {System.Text.Encoding.UTF8.GetString(data)}");
        }
        bool PickerVisible()
        {
            var picker=FindWindow(null,"Capto · 框選錄影區域");
            GetWindowThreadProcessId(picker,out var pid);
            return picker!=0 && pid==child.Id && IsWindowVisible(picker);
        }
        try {
            await Expect("version");
            await Expect("ready");
            for(int attempt=0;attempt<2;attempt++) {
                await child.StandardInput.WriteLineAsync("{\"action\":\"record\"}");
                while(!PickerVisible() || IsWindowVisible(handle)) await Task.Delay(40,timeout.Token);
                await child.StandardInput.WriteLineAsync("{\"action\":\"show\"}");
                await Expect("cancel");
                while(PickerVisible() || !IsWindowVisible(handle)) await Task.Delay(40,timeout.Token);
            }
            Console.WriteLine("Packaged recording bridge restored editor twice during selection");
        } finally {
            child.StandardInput.Close();
            await child.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(8));
            window.Close();
        }
    }
}
