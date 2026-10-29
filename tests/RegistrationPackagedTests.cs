using System;
using System.Collections.Concurrent;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Text;
using System.Threading.Tasks;
using PfIrcBridge;

internal static class RegistrationPackagedTests
{
    public static async Task Run(string source, string executable, string root)
    {
        Directory.CreateDirectory(root);
        string runtime = Path.Combine(root,"runtime.ltx"), log = Path.Combine(root,"bridge.log");
        File.WriteAllText(runtime,"[bridge]\nfailover_enabled = false\n");
        File.WriteAllText(Path.Combine(root,"pf_irc_chat_registration.ini"),
            File.ReadAllText(Path.Combine(source,"gamedata/configs/pf_irc_chat_registration.ini"))
                .Replace("register_min_connection_seconds = 60","register_min_connection_seconds = 2"));
        string pipeName = "pf_irc_chat_registration_test_" + Guid.NewGuid().ToString("N");
        var listener = new TcpListener(IPAddress.Loopback,0); listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        var received = new ConcurrentQueue<string>();
        var server = Task.Run(async () =>
        {
            using var socket = await listener.AcceptTcpClientAsync().WaitAsync(TimeSpan.FromSeconds(15));
            using var input = new StreamReader(socket.GetStream(),new UTF8Encoding(false),false,4096,true);
            await using var output = new StreamWriter(socket.GetStream(),new UTF8Encoding(false),4096,true) { AutoFlush=true, NewLine="\r\n" };
            string nick = ""; bool ready = false;
            while (await input.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(20)) is { } line)
            {
                received.Enqueue(line);
                if (line.StartsWith("NICK "))
                {
                    string next = line[5..];
                    if (ready) await output.WriteLineAsync($":{nick}!user@localhost NICK :{next}");
                    nick = next;
                }
                else if (line.StartsWith("USER ")) { ready=true; await output.WriteLineAsync($":fixture 001 {nick} :Welcome"); }
                else if (line.StartsWith("PRIVMSG NickServ :INFO ")) await output.WriteLineAsync($":NickServ!service@services.test NOTICE {nick} :{nick} is not registered.");
                else if (line.StartsWith("QUIT")) break;
            }
        });
        var launch = new ProcessStartInfo(executable) { UseShellExecute=false,CreateNoWindow=true };
        foreach (string argument in new[] {"--pipe",pipeName,"--config",runtime,"--log",log,"--identity",Path.Combine(root,"identity.ltx"),"--parent-pid",Environment.ProcessId.ToString()}) launch.ArgumentList.Add(argument);
        using var process = Process.Start(launch) ?? throw new Exception("Cannot start packaged registration bridge");
        try
        {
            async Task<NamedPipeClientStream> Attach()
            {
                var pipe = new NamedPipeClientStream(".",pipeName,PipeDirection.InOut,PipeOptions.Asynchronous);
                await pipe.ConnectAsync(10000); return pipe;
            }
            async Task<string[]> Until(StreamReader input, Func<string[],bool> match)
            {
                for (int i=0;i<100;i++)
                {
                    string line = await input.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(10)) ?? throw new Exception("IPC ended");
                    var fields = Wire.Decode(line);
                    if (match(fields)) return fields;
                    if (fields[0] is "ERROR" or "REGISTRATION_ERROR") throw new Exception("Registration IPC error: " + fields[1]);
                    if (fields[0] is "MESSAGE" or "PRIVATE_MESSAGE" or "NOTICE") throw new Exception("Registration leaked into chat");
                }
                throw new Exception("Registration snapshot missing");
            }
            await using (var pipe = await Attach())
            {
                using var input = new StreamReader(pipe,new UTF8Encoding(false),false,4096,true);
                await using var output = new StreamWriter(pipe,new UTF8Encoding(false),4096,true) {AutoFlush=true,NewLine="\n"};
                await Until(input,f=>f[0]=="HELLO");
                await output.WriteLineAsync(Wire.Encode("REGISTRATION_CHECK","primary","127.0.0.1",port.ToString(),"false","utf-8","Explorer"));
                var first = await Until(input,f=>f[0]=="REGISTRATION_STATE" && f.Length>8 && f[5]=="true");
                if (first[8]!="2" || first[6]!="true") throw new Exception("Configured countdown missing");
                await output.WriteLineAsync(Wire.Encode("REGISTRATION_CONFIRM","/msg NickServ VERIFY REGISTER Explorer EXAMPLE","0"));
                await Until(input,f=>f[0]=="REGISTRATION_ERROR" && f[1]=="reg_request_invalid");
                await output.WriteLineAsync(Wire.Encode("REGISTRATION_STEP","details"));
                await Until(input,f=>f[0]=="REGISTRATION_STATE" && f[3]=="details");
                await output.WriteLineAsync(Wire.Encode("REGISTRATION_SUBMIT","FixturePassword42","player@example.com","true"));
                await Until(input,f=>f[0]=="REGISTRATION_STATE" && f[11]=="reg_wait_required");
                await Until(input,f=>f[0]=="REGISTRATION_STATE" && f[7]=="0");
                await output.WriteLineAsync(Wire.Encode("REGISTRATION_SUBMIT","FixturePassword42","player@example.com","true"));
                await Until(input,f=>f[0]=="REGISTRATION_STATE" && f[11]=="sasl_tls_required");
            }
            await using (var pipe = await Attach())
            {
                using var input = new StreamReader(pipe,new UTF8Encoding(false),false,4096,true);
                await using var output = new StreamWriter(pipe,new UTF8Encoding(false),4096,true) {AutoFlush=true,NewLine="\n"};
                var restored = await Until(input,f=>f[0]=="REGISTRATION_STATE" && f.Length>8);
                if (restored[4]!="Explorer" || restored[7]!="0" || restored[3]!="details") throw new Exception("IPC reload reset registration");
                await output.WriteLineAsync(Wire.Encode("REGISTRATION_CHECK","primary","127.0.0.1",port.ToString(),"false","utf-8","ExplorerTwo"));
                await Until(input,f=>f[0]=="REGISTRATION_STATE" && f[4]=="ExplorerTwo" && f[5]=="true");
                if (listener.Pending()) throw new Exception("Nickname edit created another TCP connection");
                await output.WriteLineAsync(Wire.Encode("QUIT"));
                await process.WaitForExitAsync().WaitAsync(TimeSpan.FromSeconds(10));
            }
            await server.WaitAsync(TimeSpan.FromSeconds(10));
            if (received.Any(line=>line.StartsWith("JOIN ") || line.Contains("REGISTER FixturePassword42"))) throw new Exception("Registration joined a channel or bypassed TLS");
            if (File.ReadAllText(log).Contains("FixturePassword42") || File.ReadAllText(log).Contains("player@example.com")) throw new Exception("Registration secret in diagnostic log");
            if (!File.ReadAllText(log).Contains("event=registration_rx")) throw new Exception("Registration reply diagnostics missing");
            Console.WriteLine("PASS packaged registration: real EXE/IPC, one TCP connection, configured countdown, early-email gate, TLS guard, NICK reuse, F9 snapshot, no JOIN/chat/secret logs");
        }
        finally
        {
            listener.Stop();
            if (!process.HasExited) { process.Kill(); await process.WaitForExitAsync(); }
        }
    }
}
