// stand-in for stremio-shell-ng.exe in the autopatch tests. it writes its arguments to
// fake-stremio-args.txt next to it and does what fake-stremio.txt says:
//   exit <code>            ends at once with that exit code
//   pipe <name> <seconds>  opens that named pipe, like the player's ipc pipe, and stays that long
//   stay <seconds>         stays that long without a pipe
using System;
using System.IO;
using System.IO.Pipes;
using System.Reflection;
using System.Threading;

static class FakeStremio
{
    static int Main(string[] args)
    {
        string dir = Path.GetDirectoryName(Assembly.GetExecutingAssembly().Location);
        File.WriteAllText(Path.Combine(dir, "fake-stremio-args.txt"), string.Join(" ", args));
        string[] p = File.ReadAllText(Path.Combine(dir, "fake-stremio.txt")).Trim().Split(' ');
        if (p[0] == "exit") return int.Parse(p[1]);
        NamedPipeServerStream pipe = p[0] == "pipe" ? new NamedPipeServerStream(p[1], PipeDirection.InOut, 1) : null;
        Thread.Sleep(int.Parse(p[p.Length - 1]) * 1000);
        GC.KeepAlive(pipe);
        return 0;
    }
}
