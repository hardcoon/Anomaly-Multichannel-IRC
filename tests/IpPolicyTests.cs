using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Net.WebSockets;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge.Tests;

internal static class IpPolicyTests
{
    private static int checks;
    private static void Check(bool condition, string message) { if (!condition) throw new Exception(message); checks++; }
    private static async Task Rejected<T>(Func<Task> action, string message) where T:Exception
    { try { await action(); } catch(T) { checks++; return; } throw new Exception(message); }
    public static async Task Main(string[] args)
    {
        if(args.Contains("--live-wss")) { DiagnosticLog.Initialize(Environment.GetEnvironmentVariable("PF_IP_TEST_LOG")); await LiveWss(); return; }
        string id=Guid.NewGuid().ToString();
        for(int count=1;count<=16;count++)
        {
            var fields=new List<string>{"CONNECT","localhost","6697","true","utf-8","Tester",id,count.ToString()};
            for(int i=0;i<count;i++) fields.AddRange(new[]{"#test"+i,"","false",""});
            Check(ConnectionProfile.TryParse(fields.ToArray(),out var old,out _) && !old.UseIpv6,"Old IPC did not default to IPv4");
            foreach(string transport in new[]{"tcp","wss"}) foreach(bool dual in new[]{false,true})
            {
                var extended=fields.Concat(new[]{transport,"/",dual.ToString()}).ToArray();
                Check(ConnectionProfile.TryParse(extended,out var profile,out _) && profile.UseIpv6==dual,"IP mode lost in channel-count IPC");
                Check(!profile.EquivalentTo(profile with{UseIpv6=!dual}),"IP-mode change reused an old session");
            }
            Check(!ConnectionProfile.TryParse(fields.Concat(new[]{"tcp","/","sometimes"}).ToArray(),out _,out _),"Invalid IP flag accepted");
        }
        foreach(bool dual in new[]{false,true})
        {
            Check(ConnectionProfile.TryRegistration(new[]{"REGISTRATION_CHECK","main-1","localhost","7002","true","utf-8","Tester","wss","/",dual.ToString()},out var profile,out _) && profile.UseIpv6==dual,"Registration lost global IP mode");
        }
        await ConnectV4(false); await ConnectV4(true);
        await Rejected<SocketException>(async()=>{using var c=await IrcConnection.ConnectTcpAsync("::1",1,false,TimeSpan.FromSeconds(1),CancellationToken.None);},"IPv4-only mode opened an IPv6 connection");
        using(var stop=new CancellationTokenSource())
        { stop.Cancel(); await Rejected<OperationCanceledException>(async()=>{using var c=await IrcConnection.ConnectTcpAsync("127.0.0.1",1,false,TimeSpan.FromSeconds(1),stop.Token);},"Connect ignored cancellation"); }
        if(System.Net.Sockets.Socket.OSSupportsIPv6) await ConnectV6();
        else Console.WriteLine("SKIP: IPv6 loopback is unavailable on this test host");
        foreach(string mode in new[]{"ok","bad_accept","bad_protocol","extension","duplicate","oversize","timeout"}) await Upgrade(mode);
        Console.WriteLine($"PASS IP policy: {checks} checks; real IPv4/IPv6 sockets, IPv4-only rejection, fallback, registration IPC, bounded WebSocket upgrade and cleanup");
    }
    private static async Task ConnectV4(bool dual)
    {
        var listener=new TcpListener(IPAddress.Loopback,0);listener.Start();
        using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(5));
        try
        {
            var accepted=listener.AcceptTcpClientAsync();
            using(var client=await IrcConnection.ConnectTcpAsync("localhost",((IPEndPoint)listener.LocalEndpoint).Port,dual,TimeSpan.FromSeconds(4),stop.Token))
            {
                Check(client.Client.AddressFamily==AddressFamily.InterNetwork,"IPv4 used an IPv6-mapped socket");
                using var server=await accepted.WaitAsync(stop.Token);
                await client.GetStream().WriteAsync(new byte[]{42},stop.Token);
                byte[] b=new byte[1];Check(await server.GetStream().ReadAsync(b,stop.Token)==1 && b[0]==42,"Selected IPv4 socket did not carry data");
            }
        } finally {listener.Stop();}
    }
    private static async Task ConnectV6()
    {
        var listener=new TcpListener(IPAddress.IPv6Loopback,0);listener.Server.DualMode=false;listener.Start();
        using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(4));
        try
        {
            var accepted=listener.AcceptTcpClientAsync();
            using var client=await IrcConnection.ConnectTcpAsync("::1",((IPEndPoint)listener.LocalEndpoint).Port,true,TimeSpan.FromSeconds(3),stop.Token);
            using var server=await accepted.WaitAsync(stop.Token);
            Check(client.Client.AddressFamily==AddressFamily.InterNetworkV6 && !client.Client.DualMode,"Dual mode did not allow a real IPv6 socket");
        } finally {listener.Stop();}
    }
    private static async Task<string> Header(Stream stream,CancellationToken token)
    {
        var builder=new StringBuilder();byte[] b=new byte[1];
        while(!builder.ToString().EndsWith("\r\n\r\n"))
        { if(await stream.ReadAsync(b,token)==0 || builder.Length>8192) throw new IOException("Header limit");builder.Append((char)b[0]); }
        return builder.ToString();
    }
    private static async Task Upgrade(string mode)
    {
        var listener=new TcpListener(IPAddress.Loopback,0);listener.Start();
        using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(5));
        Task server=Task.Run(async()=>{
            using var accepted=await listener.AcceptTcpClientAsync().WaitAsync(stop.Token);
            using var stream=accepted.GetStream();string header=await Header(stream,stop.Token);
            Check(header.StartsWith("GET /irc HTTP/1.1\r\n") && header.Contains("Host: localhost:"),"Upgrade lost host/path");
            if(mode=="timeout") {byte[] probe=new byte[1];await stream.ReadAsync(probe,stop.Token);return;}
            string key=header.Split("\r\n").Single(x=>x.StartsWith("Sec-WebSocket-Key:")).Split(':',2)[1].Trim();
            string accept=Convert.ToBase64String(SHA1.HashData(Encoding.ASCII.GetBytes(key+"258EAFA5-E914-47DA-95CA-C5AB0DC85B11")));
            if(mode=="bad_accept") accept="invalid";
            string extra=mode=="extension"?"Sec-WebSocket-Extensions: permessage-deflate\r\n":mode=="duplicate"?"Sec-WebSocket-Accept: "+accept+"\r\n":"";
            string response=mode=="oversize"?new string('x',8193):"HTTP/1.1 101 Switching Protocols\r\nUpgrade: websocket\r\nConnection: keep-alive, Upgrade\r\nSec-WebSocket-Accept: "+accept+"\r\nSec-WebSocket-Protocol: "+(mode=="bad_protocol"?"unrequested":"binary.ircv3.net")+"\r\n"+extra+"\r\n";
            await stream.WriteAsync(Encoding.ASCII.GetBytes(response),stop.Token);
            if(mode!="ok") {byte[] b=new byte[1];try{Check(await stream.ReadAsync(b,stop.Token)==0,"Client sent data after invalid upgrade");}catch(IOException){} return;}
            using var socket=WebSocket.CreateFromStream(stream,true,"binary.ircv3.net",TimeSpan.FromSeconds(30));
            await socket.SendAsync(Encoding.UTF8.GetBytes("PING :policy"),WebSocketMessageType.Binary,true,stop.Token);
            byte[] data=new byte[256];var message=await socket.ReceiveAsync(data,stop.Token);
            Check(Encoding.UTF8.GetString(data,0,message.Count)=="QUIT :policy-test","QUIT framing changed");
        });
        try
        {
            using var tcp=await IrcConnection.ConnectTcpAsync("localhost",((IPEndPoint)listener.LocalEndpoint).Port,false,TimeSpan.FromSeconds(3),stop.Token);
            using var stream=tcp.GetStream();
            var uri=new Uri($"wss://localhost:{((IPEndPoint)listener.LocalEndpoint).Port}/irc");
            if(mode=="timeout")
            {
                using var shortStop=new CancellationTokenSource(100);
                await Rejected<OperationCanceledException>(async()=>{using var s=await WebSocketUpgrade.OpenAsync(stream,uri,true,shortStop.Token);},"Upgrade ignored deadline");
            }
            else if(mode!="ok") await Rejected<WebSocketException>(async()=>{using var s=await WebSocketUpgrade.OpenAsync(stream,uri,true,stop.Token);},"Invalid upgrade accepted");
            else
            {
                using var socket=await WebSocketUpgrade.OpenAsync(stream,uri,true,stop.Token);
                using var irc=new WebSocketIrcStream(socket,"utf-8");
                using var reader=new StreamReader(irc,Encoding.UTF8,false,128,true);
                Check(await reader.ReadLineAsync().WaitAsync(stop.Token)=="PING :policy","Existing stream did not receive WebSocket data");
                await irc.WriteAsync(Encoding.UTF8.GetBytes("QUIT :policy-test\r\n"),stop.Token);
                Check(tcp.Client.AddressFamily==AddressFamily.InterNetwork,"WebSocket used a hidden IPv6 socket");
            }
        } finally {listener.Stop();}
        await server;
    }
    private static async Task LiveWss()
    {
        using var stop=new CancellationTokenSource(TimeSpan.FromSeconds(25));
        var profile=new ConnectionProfile("irc.hybridirc.com",7002,true,"utf-8","Diag_"+Guid.NewGuid().ToString("N")[..8],Array.Empty<ChannelProfile>(),Guid.NewGuid(),"wss","/",false);
        using var connection=await IrcConnection.OpenAsync(profile,profile.Address,TimeSpan.FromSeconds(15),stop.Token);
        using var reader=new StreamReader(connection.Stream,Encoding.UTF8,false,1024,true);
        using var writer=new StreamWriter(connection.Stream,new UTF8Encoding(false),1024,true){AutoFlush=true,NewLine="\r\n"};
        await writer.WriteLineAsync("NICK "+profile.Nick);await writer.WriteLineAsync("USER ircdiag 0 * :IPv4 transport verification");
        bool ready=false;
        for(int i=0;i<100;i++)
        {
            string line=await reader.ReadLineAsync().WaitAsync(stop.Token)??throw new IOException("Server closed");
            if(line.StartsWith("PING "))await writer.WriteLineAsync("PONG "+line[5..]);
            if(line.Contains(" 001 ")){ready=true;break;}
            if(line.StartsWith("ERROR "))throw new IOException("Server rejected the single guest probe");
        }
        await writer.WriteLineAsync("QUIT :IPv4 transport verification complete");
        Check(ready,"WSS guest registration not confirmed");
        Console.WriteLine("PASS LIVE: IPv4-only TCP/TLS/WSS, validated certificate, guest welcome, QUIT sent; no channels/authentication commands");
    }
}
