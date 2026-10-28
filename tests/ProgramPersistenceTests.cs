using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Reflection;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge.Tests;

internal static class ProgramPersistenceTests
{
    private const BindingFlags All = BindingFlags.Instance | BindingFlags.Static | BindingFlags.Public | BindingFlags.NonPublic;

    private static IrcSession? FindSession(object start)
    {
        var queue = new Queue<(object Value, int Depth)>();
        var seen = new HashSet<object>(ReferenceEqualityComparer.Instance);
        queue.Enqueue((start, 0));
        while (queue.Count > 0)
        {
            var (value, depth) = queue.Dequeue();
            if (!seen.Add(value)) continue;
            if (value is IrcSession session) return session;
            if (depth > 7) continue;
            for (Type? type = value.GetType(); type != null; type = type.BaseType)
                foreach (var field in type.GetFields(All | BindingFlags.DeclaredOnly))
                {
                    if (field.IsStatic || field.FieldType.IsPrimitive || field.FieldType == typeof(string)) continue;
                    object? child;
                    try { child = field.GetValue(value); } catch { continue; }
                    if (child == null) continue;
                    string name = child.GetType().FullName ?? "";
                    if (name.StartsWith("PfIrcBridge.") || name.Contains("AsyncStateMachineBox")) queue.Enqueue((child, depth + 1));
                }
        }
        return null;
    }

    public static async Task Run(string root)
    {
        string name = "pf_irc_chat_persistence_" + Guid.NewGuid().ToString("N");
        var optionsType = typeof(Program).GetNestedType("LaunchOptions", BindingFlags.NonPublic)!;
        var options = optionsType.GetConstructors(All).Single(c => c.GetParameters().Length == 5)
            .Invoke(new object?[] { name, null, null, null, Path.Combine(root, "persistence-identity.ltx") });
        using var lifetime = new CancellationTokenSource();
        var task = (Task)typeof(Program).GetMethod("RunPipeServerAsync", All)!.Invoke(null,
            new object[] { options, BridgeSettings.Defaults, lifetime.Token })!;
        var listener = new TcpListener(IPAddress.Loopback, 0);
        listener.Start();
        int port = ((IPEndPoint)listener.LocalEndpoint).Port;
        string nick = "Auth" + Guid.NewGuid().ToString("N").Substring(0, 12);
        const string password = "Example callback % password";
        var store = new CredentialStore();
        try
        {
            using var pipe = new NamedPipeClientStream(".", name, PipeDirection.InOut, PipeOptions.Asynchronous);
            await pipe.ConnectAsync(5000);
            using var reader = new StreamReader(pipe, new UTF8Encoding(false), false, 4096, true);
            await using var writer = new StreamWriter(pipe, new UTF8Encoding(false), 4096, true) { AutoFlush = true, NewLine = "\n" };
            async Task Until(string command, string? state = null)
            {
                for (int count = 0; count < 40; count++)
                {
                    var line = await reader.ReadLineAsync().WaitAsync(TimeSpan.FromSeconds(5)) ?? throw new Exception("Persistence test pipe closed.");
                    var fields = Wire.Decode(line);
                    if (fields[0] == command && (state == null || fields[1] == state)) return;
                }
                throw new Exception("Missing persistence response.");
            }
            await Until("HELLO"); await Until("SESSION");
            await writer.WriteLineAsync(Wire.Encode("CONNECT_AUTH", "127.0.0.1", port.ToString(), "true", "utf-8", nick,
                Guid.NewGuid().ToString(), "2", "#test", "", "false", "", "#test2", "", "false", "", password, "save"));
            await Until("STATE", "connecting");
            var session = FindSession(task) ?? throw new Exception("No persistence test session.");
            var callback = (Func<Task>)typeof(IrcSession).GetField("onAuthenticated", All)!.GetValue(session)!;
            // Invoke only the post-SASL callback: no real account or remote IRC service is used.
            for (int pass = 0; pass < 3; pass++)
            {
                if (pass == 1)
                {
                    await writer.WriteLineAsync(Wire.Encode("CREDENTIALS_LOAD", "probe", "127.0.0.1", port.ToString(), nick));
                    await Until("CREDENTIALS");
                }
                if (pass == 2)
                {
                    await writer.WriteLineAsync("SET_PRESENCE\taway");
                    await writer.WriteLineAsync("PING");
                    await Until("PONG");
                }
                await callback();
                if (store.Load("127.0.0.1", port, nick) != password)
                    throw new Exception("Delayed SASL callback lost command-local profile data.");
                store.Delete("127.0.0.1", port, nick);
            }
        }
        finally
        {
            store.Delete("127.0.0.1", port, nick);
            lifetime.Cancel(); listener.Stop();
            try { await task.WaitAsync(TimeSpan.FromSeconds(5)); } catch (OperationCanceledException) { }
        }
        Console.WriteLine("PASS persistence regression: actual IPC handler callback saves after command cleanup, credential queries and presence commands.");
    }
}
