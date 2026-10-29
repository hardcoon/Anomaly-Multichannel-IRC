using System;
using System.Collections.Concurrent;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Pipes;
using System.Linq;
using System.Security.AccessControl;
using System.Security.Principal;
using System.Text;
using System.Threading;
using System.Threading.Tasks;

namespace PfIrcBridge;

internal static class Program
{
	private sealed record LaunchOptions(string PipeName, int? ParentProcessId, string? LogPath, string? ConfigPath, string? IdentityPath);

	private sealed class IpcEmitter : IAsyncDisposable
	{
		private sealed record BufferedEvent(DateTime CreatedUtc, string[] Fields);

		private const int MaxBufferedMessages = 100;

		private static readonly TimeSpan MaxBufferedAge = TimeSpan.FromMinutes(5.0);

		private readonly SemaphoreSlim writeLock = new SemaphoreSlim(1, 1);

		private readonly Queue<BufferedEvent> bufferedEvents = new Queue<BufferedEvent>();

		private StreamWriter? writer;

		private NamedPipeServerStream? pipe;

		private long clientId;

		private bool replayPending;

		private int droppedExpired;

		private int droppedByLimit;

		public async Task AttachAsync(long id, StreamWriter value, NamedPipeServerStream serverPipe, CancellationToken cancellationToken)
		{
			await writeLock.WaitAsync(cancellationToken);
			NamedPipeServerStream namedPipeServerStream;
			try
			{
				namedPipeServerStream = pipe;
				clientId = id;
				writer = value;
				pipe = serverPipe;
				replayPending = true;
			}
			finally
			{
				writeLock.Release();
			}
			if (namedPipeServerStream != null && namedPipeServerStream != serverPipe)
			{
				try
				{
					await namedPipeServerStream.DisposeAsync();
				}
				catch
				{
				}
			}
		}

		public async Task DetachAsync(long id)
		{
			await writeLock.WaitAsync();
			try
			{
				if (clientId == id)
				{
					writer = null;
					pipe = null;
					clientId = 0L;
					replayPending = false;
				}
			}
			finally
			{
				writeLock.Release();
			}
		}

		public async Task EmitAsync(string[] fields)
		{
			await writeLock.WaitAsync();
			try
			{
				bool bufferable = ShouldBuffer(fields);
				if (writer == null || (replayPending && bufferable))
				{
					if (bufferable)
					{
						BufferUnsafe(fields, DateTime.UtcNow);
					}
					return;
				}
				try
				{
					await writer.WriteLineAsync(Wire.Encode(fields));
					await writer.FlushAsync();
				}
				catch (IOException)
				{
					writer = null;
					clientId = 0L;
					replayPending = false;
					if (bufferable)
					{
						BufferUnsafe(fields, DateTime.UtcNow);
					}
				}
				catch (ObjectDisposedException)
				{
					writer = null;
					clientId = 0L;
					replayPending = false;
					if (bufferable)
					{
						BufferUnsafe(fields, DateTime.UtcNow);
					}
				}
			}
			finally
			{
				writeLock.Release();
			}
		}

		public async Task FlushBufferedAsync(long id, CancellationToken cancellationToken)
		{
			await writeLock.WaitAsync(cancellationToken);
			try
			{
				if (writer == null || clientId != id)
				{
					return;
				}
				PruneExpiredUnsafe(DateTime.UtcNow);
				int bufferedCount = bufferedEvents.Count;
				try
				{
					while (bufferedEvents.Count != 0)
					{
						BufferedEvent bufferedEvent = bufferedEvents.Peek();
						await writer.WriteLineAsync(Wire.Encode(bufferedEvent.Fields));
						await writer.FlushAsync();
						bufferedEvents.Dequeue();
					}
					replayPending = false;
					if (bufferedCount != 0 || droppedExpired != 0 || droppedByLimit != 0)
					{
						DiagnosticLog.Write("ipc_backlog_flushed", $"client={id} messages={bufferedCount} dropped_expired={droppedExpired} dropped_limit={droppedByLimit}");
					}
					droppedExpired = 0;
					droppedByLimit = 0;
				}
				catch (IOException)
				{
					writer = null;
					clientId = 0L;
					replayPending = false;
				}
				catch (ObjectDisposedException)
				{
					writer = null;
					clientId = 0L;
					replayPending = false;
				}
			}
			finally
			{
				writeLock.Release();
			}
		}

		private static bool ShouldBuffer(string[] fields)
		{
			if (fields.Length == 0)
			{
				return false;
			}
			return fields[0] == "MESSAGE" || fields[0] == "PRIVATE_MESSAGE" || fields[0] == "NOTICE";
		}

		private void BufferUnsafe(string[] fields, DateTime nowUtc)
		{
			PruneExpiredUnsafe(nowUtc);
			if (bufferedEvents.Count == 0)
			{
				DiagnosticLog.Write("ipc_backlog_started", $"limit={MaxBufferedMessages} ttl_seconds={(int)MaxBufferedAge.TotalSeconds}");
			}
			while (bufferedEvents.Count >= MaxBufferedMessages)
			{
				bufferedEvents.Dequeue();
				droppedByLimit++;
			}
			bufferedEvents.Enqueue(new BufferedEvent(nowUtc, (string[])fields.Clone()));
		}

		private void PruneExpiredUnsafe(DateTime nowUtc)
		{
			DateTime cutoff = nowUtc - MaxBufferedAge;
			while (bufferedEvents.Count != 0 && bufferedEvents.Peek().CreatedUtc < cutoff)
			{
				bufferedEvents.Dequeue();
				droppedExpired++;
			}
		}

		public async ValueTask DisposeAsync()
		{
			await writeLock.WaitAsync();
			NamedPipeServerStream namedPipeServerStream = pipe;
			writer = null;
			pipe = null;
			clientId = 0L;
			replayPending = false;
			bufferedEvents.Clear();
			writeLock.Release();
			if (namedPipeServerStream != null)
			{
				try
				{
					await namedPipeServerStream.DisposeAsync();
				}
				catch
				{
				}
			}
			writeLock.Dispose();
		}
	}

	private static readonly CancellationTokenSource Shutdown = new CancellationTokenSource();

	public static async Task<int> Main(string[] args)
	{
		Console.InputEncoding = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: false);
		Console.OutputEncoding = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: false);
		LaunchOptions launchOptions = ParseOptions(args);
		if ((object)launchOptions == null)
		{
			Console.Error.WriteLine("Usage: pf_irc_bridge.exe --pipe pf_irc_chat_<token> [--parent-pid <xrEngine pid>] [--log <path>] [--config <path>] [--identity <path>]");
			return 2;
		}
		DiagnosticLog.Initialize(launchOptions.LogPath);
		DiagnosticLog.Write("helper_start", $"pipe={launchOptions.PipeName} parent_pid={launchOptions.ParentProcessId?.ToString() ?? "none"} " + "config=" + (launchOptions.ConfigPath ?? "defaults") + " identity=" + (launchOptions.IdentityPath == null ? "legacy" : "managed"));
		if (launchOptions.IdentityPath != null)
		{
			try
			{
				DeviceIdentity.SyncResult syncResult = DeviceIdentity.Synchronize(launchOptions.IdentityPath);
				DiagnosticLog.Write("identity_sync", $"source={syncResult.Source} rewritten={syncResult.Rewritten.ToString().ToLowerInvariant()}");
			}
			catch (Exception ex)
			{
				DiagnosticLog.Write("identity_sync_failed", ex.GetType().Name + ": " + ex.Message);
				Console.Error.WriteLine("Device identity could not be synchronized: " + ex.Message);
				return 1;
			}
		}
		BridgeSettings bridgeSettings = BridgeSettings.Load(launchOptions.ConfigPath);
		using Semaphore instanceGate = new Semaphore(1, 1, "Local\\" + launchOptions.PipeName + "_instance");
		bool ownsInstance = false;
		try
		{
			ownsInstance = instanceGate.WaitOne(0, exitContext: false);
			if (!ownsInstance)
			{
				DiagnosticLog.Write("singleton_refused", "another helper already owns this game pipe");
				return 0;
			}
			DiagnosticLog.Write("singleton_acquired");
			Console.CancelKeyPress += delegate(object? _, ConsoleCancelEventArgs eventArgs)
			{
				eventArgs.Cancel = true;
				Shutdown.Cancel();
			};
			try
			{
				await RunPipeServerAsync(launchOptions, bridgeSettings, Shutdown.Token);
				return 0;
			}
			catch (OperationCanceledException)
			{
				return 0;
			}
			catch (Exception ex2)
			{
				DiagnosticLog.Write("helper_fatal", ex2.GetType().Name + ": " + ex2.Message);
				Console.Error.WriteLine(ex2.Message);
				return 1;
			}
		}
		finally
		{
			if (ownsInstance)
			{
				instanceGate.Release();
			}
			DiagnosticLog.Write("helper_stop");
		}
	}

	private static LaunchOptions? ParseOptions(string[] args)
	{
		int num = args.Length;
		if (num != 2 && num != 4 && num != 6 && num != 8 && num != 10)
		{
			return null;
		}
		string text = null;
		int? parentProcessId = null;
		string logPath = null;
		string configPath = null;
		string identityPath = null;
		for (int i = 0; i < args.Length; i += 2)
		{
			if (args[i].Equals("--pipe", StringComparison.OrdinalIgnoreCase))
			{
				text = args[i + 1].Trim();
				continue;
			}
			if (args[i].Equals("--parent-pid", StringComparison.OrdinalIgnoreCase) && int.TryParse(args[i + 1], out var result) && result > 0)
			{
				parentProcessId = result;
				continue;
			}
			if (args[i].Equals("--log", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(args[i + 1]))
			{
				logPath = args[i + 1].Trim();
				continue;
			}
			if (args[i].Equals("--config", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(args[i + 1]))
			{
				configPath = args[i + 1].Trim();
				continue;
			}
			if (args[i].Equals("--identity", StringComparison.OrdinalIgnoreCase) && !string.IsNullOrWhiteSpace(args[i + 1]))
			{
				identityPath = args[i + 1].Trim();
				continue;
			}
			return null;
		}
		if (text != null)
		{
			num = text.Length;
			if (num >= 8 && num <= 100 && text.StartsWith("pf_irc_chat_", StringComparison.Ordinal) && !text.Any((char character) => !char.IsLetterOrDigit(character) && character != '_'))
			{
				return new LaunchOptions(text, parentProcessId, logPath, configPath, identityPath);
			}
		}
		return null;
	}

	private static async Task MonitorParentAsync(int parentProcessId, CancellationTokenSource lifetime)
	{
		try
		{
			using Process parent = Process.GetProcessById(parentProcessId);
			await parent.WaitForExitAsync(lifetime.Token);
			if (!lifetime.IsCancellationRequested)
			{
				DiagnosticLog.Write("parent_exit", $"parent_pid={parentProcessId}");
				lifetime.Cancel();
			}
		}
		catch (ArgumentException)
		{
			if (!lifetime.IsCancellationRequested)
			{
				DiagnosticLog.Write("parent_missing", $"parent_pid={parentProcessId}");
				lifetime.Cancel();
			}
		}
		catch (OperationCanceledException)
		{
		}
	}

	private static async Task RunPipeServerAsync(LaunchOptions options, BridgeSettings bridgeSettings, CancellationToken applicationToken)
	{
		CancellationTokenSource lifetime = CancellationTokenSource.CreateLinkedTokenSource(applicationToken);
		CancellationToken cancellationToken;
		IpcEmitter emitter;
		SemaphoreSlim sessionLock;
		IrcSession session;
		RegistrationSession? registration = null;
		try
		{
			cancellationToken = lifetime.Token;
			int? parentProcessId = options.ParentProcessId;
			Task task;
			if (parentProcessId.HasValue)
			{
				int valueOrDefault = parentProcessId.GetValueOrDefault();
				task = MonitorParentAsync(valueOrDefault, lifetime);
			}
			else
			{
				task = Task.CompletedTask;
			}
			Task parentMonitor = task;
			SecurityIdentifier identity = WindowsIdentity.GetCurrent().User ?? throw new InvalidOperationException("Current Windows user SID is unavailable.");
			PipeSecurity security = new PipeSecurity();
			security.SetAccessRuleProtection(isProtected: true, preserveInheritance: false);
			security.AddAccessRule(new PipeAccessRule(identity, PipeAccessRights.FullControl, AccessControlType.Allow));
			emitter = new IpcEmitter();
			try
			{
				sessionLock = new SemaphoreSlim(1, 1);
				try
				{
					ConcurrentDictionary<long, Task> clients = new ConcurrentDictionary<long, Task>();
					session = null;
					long nextClientId = 0L;
					try
					{
						_ = 1;
						try
						{
							while (!cancellationToken.IsCancellationRequested)
							{
								if (options.IdentityPath != null)
								{
									try
									{
										DeviceIdentity.SyncResult syncResult = DeviceIdentity.Synchronize(options.IdentityPath);
										if (syncResult.Rewritten)
										{
											DiagnosticLog.Write("identity_repaired", $"source={syncResult.Source}");
										}
									}
									catch (Exception ex)
									{
										DiagnosticLog.Write("identity_repair_failed", ex.GetType().Name + ": " + ex.Message);
									}
								}
								NamedPipeServerStream pipe = NamedPipeServerStreamAcl.Create(options.PipeName, PipeDirection.InOut, -1, PipeTransmissionMode.Byte, PipeOptions.WriteThrough | PipeOptions.Asynchronous, 8192, 8192, security);
								try
								{
									await pipe.WaitForConnectionAsync(cancellationToken);
								}
								catch
								{
									await pipe.DisposeAsync();
									throw;
								}
								long id = Interlocked.Increment(ref nextClientId);
								Task task2 = HandleClientAsync(id, pipe);
								clients[id] = task2;
								_ = task2.ContinueWith((Task completedTask) => clients.TryRemove(id, out Task _), CancellationToken.None, TaskContinuationOptions.ExecuteSynchronously, TaskScheduler.Default);
							}
						}
						catch (OperationCanceledException) when (cancellationToken.IsCancellationRequested)
						{
						}
					}
					finally
					{
						lifetime.Cancel();
						await sessionLock.WaitAsync();
						try
						{
							if (registration != null) { await registration.DisposeAsync(); registration = null; }
							if (session != null)
							{
								await session.DisposeAsync();
								session = null;
							}
						}
						finally
						{
							sessionLock.Release();
						}
						try
						{
							await Task.WhenAll(clients.Values);
						}
						catch
						{
						}
						try
						{
							await parentMonitor;
						}
						catch
						{
						}
					}
				}
				finally
				{
					if (sessionLock != null)
					{
						((IDisposable)sessionLock).Dispose();
					}
				}
			}
			finally
			{
				if (emitter != null)
				{
					await ((IAsyncDisposable)emitter).DisposeAsync();
				}
			}
		}
		finally
		{
			if (lifetime != null)
			{
				((IDisposable)lifetime).Dispose();
			}
		}
		async Task EmitSessionSnapshotAsync()
		{
			await sessionLock.WaitAsync(cancellationToken);
			try
			{
				if (registration != null)
				{
					await registration.SnapshotAsync();
				}
				else if (session == null)
				{
					await emitter.EmitAsync(new string[2] { "SESSION", "none" });
				}
				else
				{
					await session.EmitResumeSnapshotAsync();
				}
			}
			finally
			{
				sessionLock.Release();
			}
		}
		async Task HandleClientAsync(long num, NamedPipeServerStream namedPipeServerStream)
		{
			await using (namedPipeServerStream)
			{
				using StreamReader reader = new StreamReader(namedPipeServerStream, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: false), detectEncodingFromByteOrderMarks: false, 4096, leaveOpen: true);
				await using StreamWriter writer = new StreamWriter(namedPipeServerStream, new UTF8Encoding(encoderShouldEmitUTF8Identifier: false, throwOnInvalidBytes: false), 4096, leaveOpen: true)
				{
					NewLine = "\n",
					AutoFlush = true
				};
				await emitter.AttachAsync(num, writer, namedPipeServerStream, cancellationToken);
				DiagnosticLog.Write("ipc_attach", $"client={num}");
				try
				{
					await emitter.EmitAsync(new string[4]
					{
						"HELLO",
						"5",
						Environment.ProcessId.ToString(),
						options.ParentProcessId?.ToString() ?? string.Empty
					});
					await EmitSessionSnapshotAsync();
					await emitter.FlushBufferedAsync(num, cancellationToken);
					while (!cancellationToken.IsCancellationRequested && namedPipeServerStream.IsConnected)
					{
						string text;
						try
						{
							text = await reader.ReadLineAsync().WaitAsync(cancellationToken);
						}
						catch (IOException)
						{
							break;
						}
						catch (OperationCanceledException)
						{
							break;
						}
						if (text == null)
						{
							break;
						}
						if (text.Length > 16384)
						{
							await emitter.EmitAsync(new string[3] { "ERROR", "ipc_line_too_long", "IPC command exceeded the safety limit." });
						}
						else
						{
							string[] fields;
							try
							{
								fields = Wire.Decode(text);
							}
							catch
							{
								await emitter.EmitAsync(new string[3] { "ERROR", "ipc_invalid", "IPC command could not be decoded." });
								continue;
							}
							if (fields.Length != 0)
							{
								string text2 = fields[0].ToUpperInvariant();
								DiagnosticLog.Write("ipc_command", text2 switch
								{
									"SEND" => $"client={num} command=SEND message_chars={((fields.Length > 1) ? fields[1].Length : 0)}",
									"SEND_CHANNEL" => $"client={num} command=SEND_CHANNEL channel={((fields.Length > 1) ? fields[1] : string.Empty)} message_chars={((fields.Length > 2) ? fields[2].Length : 0)}",
									"SEND_PRIVATE" => $"client={num} command=SEND_PRIVATE message_chars={((fields.Length > 2) ? fields[2].Length : 0)}",
									_ => $"client={num} command={text2} fields={fields.Length}",
								});
								bool quit = false;
								await sessionLock.WaitAsync(cancellationToken);
								try
								{
									ConnectionProfile profile;
									switch (fields[0].ToUpperInvariant())
									{
									case "REGISTRATION_CHECK":
									case "REGISTRATION_STEP":
									case "REGISTRATION_SUBMIT":
									case "REGISTRATION_CONFIRM":
									case "REGISTRATION_STATUS":
									{
									    try
									    {
									        if (fields[0] == "REGISTRATION_CHECK")
									        {
									            if (session != null && !session.IsFinished)
									                throw new InvalidOperationException("An IRC chat session is active.");
									            if (!ConnectionProfile.TryRegistration(fields, out var registrationProfile, out _) || registrationProfile == null)
									                throw new PermanentIrcException("reg_request_invalid", "Invalid registration profile.");
									            if (registration == null || !registration.Matches(registrationProfile, fields[1]))
									            {
									                var rules = RegistrationRules.Load(options.ConfigPath, fields[1]);
									                if (registration != null) await registration.DisposeAsync();
									                registration = new RegistrationSession(registrationProfile, fields[1], rules, emitter.EmitAsync);
									            }
									            await registration.CheckAsync(fields[6]);
									        }
									        else if (registration == null)
									        {
									            await emitter.EmitAsync(new[] { "REGISTRATION_STATE", "none" });
									        }
									        else if (fields[0] == "REGISTRATION_STEP" && fields.Length == 2) await registration.StepAsync(fields[1]);
									        else if (fields[0] == "REGISTRATION_SUBMIT" && fields.Length == 4 && ConnectionProfile.TryBool(fields[3], out bool rememberRegistration))
									            await registration.SubmitAsync(fields[1], fields[2], rememberRegistration);
									        else if (fields[0] == "REGISTRATION_CONFIRM" && fields.Length == 2) await registration.ConfirmAsync(fields[1]);
									        else if (fields[0] == "REGISTRATION_STATUS" && fields.Length == 1) await registration.SnapshotAsync();
									        else throw new PermanentIrcException("reg_request_invalid", "Invalid registration request.");
									    }
									    catch (Exception error)
									    {
									        DiagnosticLog.Write("registration_request_failed", error.GetType().Name);
									        await emitter.EmitAsync(new[] { "REGISTRATION_ERROR", error is PermanentIrcException requestError ? requestError.Code : error is InvalidDataException ? "reg_config_invalid" : "reg_connection_failed" });
									    }
									    break;
									}
									case "CREDENTIALS_LOAD":
									{
										string request = fields.Length > 1 ? fields[1] : string.Empty;
										try
										{
											if (fields.Length != 5 || !int.TryParse(fields[3], out int credentialPort))
												throw new IOException("Invalid credential request.");
											string? password = new CredentialStore().Load(fields[2], credentialPort, fields[4]);
											// Current-user-only named pipe. Never buffer or echo this as a chat event.
											await emitter.EmitAsync(new[] { "CREDENTIALS", request, password ?? "", "" });
										}
										catch (Exception credentialError)
										{
											CredentialStore.LogFailure("load", credentialError);
											await emitter.EmitAsync(new[] { "CREDENTIALS", request, "", "credentials_unavailable" });
										}
										break;
									}
									case "REGISTRATION_LOGIN":
									case "CONNECT_AUTH":
									case "CONNECT":
									{
										bool withAuth = fields[0].Equals("CONNECT_AUTH", StringComparison.OrdinalIgnoreCase);
										bool registrationLogin = fields[0].Equals("REGISTRATION_LOGIN", StringComparison.OrdinalIgnoreCase);
										string[] profileFields = withAuth && fields.Length >= 2 ? fields[..^2] : fields;
										if (!ConnectionProfile.TryParse(profileFields, out profile, out string error2) || (object)profile == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "profile_invalid", error2 });
										}
										else
										{
											SaslCredentials? credentials = null;
											CredentialStore? store = null;
											try
											{
												if (registrationLogin)
                                                {
                                                    if (registration == null) throw new PermanentIrcException("reg_not_confirmed", "Registration is not confirmed.");
                                                    credentials = registration.Credentials(profile);
                                                }
                                                else if (withAuth)
												{
													string password = fields[^2];
													string mode = fields[^1];
													if (mode != "auto" && mode != "none" && mode != "memory" && mode != "save")
														throw new PermanentIrcException("sasl_password_invalid", "Invalid password login options.");
													DiagnosticLog.Write("credential_login", $"mode={mode} password_supplied={password.Length != 0} tls={profile.UseTls}");
													if (mode == "auto")
													{
														store = new CredentialStore();
														password = store.Load(profile.Address, profile.Port, profile.Nick) ?? "";
													}
													if (password.Length != 0 && mode != "none")
													{
														if (!profile.UseTls) throw new PermanentIrcException("sasl_tls_required", "Password login requires TLS.");
														credentials = new SaslCredentials(profile.Nick, password, mode == "save" || mode == "auto");
													}
													DiagnosticLog.Write("account_auth_selection", $"mode={mode} sasl={credentials != null}");
													if (mode == "memory")
													{
														// Explicit password login without Remember forgets the old value.
														// A guest login must never erase the account's saved password.
														try { new CredentialStore().Delete(profile.Address, profile.Port, profile.Nick); }
														catch (Exception cleanupError) { CredentialStore.LogFailure("forget", cleanupError); }
													}
												}
											}
											catch (PermanentIrcException authError)
											{
												await emitter.EmitAsync(new[] { "ERROR", authError.Code, authError.Message });
												break;
											}
											catch (Exception credentialError)
											{
												CredentialStore.LogFailure("resolve", credentialError);
												await emitter.EmitAsync(new[] { "ERROR", "credentials_unavailable", "Saved account credentials could not be accessed." });
												break;
												}
											if (registration != null)
                                            {
                                                await registration.DisposeAsync();
                                                registration = null;
                                            }
											if (options.IdentityPath != null)
											{
												try
												{
													DeviceIdentity.SyncResult syncResult = DeviceIdentity.Synchronize(options.IdentityPath);
													if (profile.InstallId != syncResult.Id)
													{
														DiagnosticLog.Write("identity_input_overridden", "CONNECT used the bridge-managed device identity");
														profile = profile with { InstallId = syncResult.Id };
													}
												}
												catch (Exception ex)
												{
													DiagnosticLog.Write("identity_connect_failed", ex.GetType().Name + ": " + ex.Message);
													await emitter.EmitAsync(new string[3] { "ERROR", "identity_unavailable", "The stable device identity could not be synchronized." });
													break;
												}
											}
											if (session != null && session.MatchesProfile(profile) && session.MatchesCredentials(credentials) && !session.IsFinished)
											{
												DiagnosticLog.Write("connect_idempotent", "active profile retained");
												await session.EmitResumeSnapshotAsync();
											}
											else
											{
												if (session != null)
												{
													DiagnosticLog.Write("connect_replace", session.IsFinished ? "previous session finished; starting an explicit new attempt" : "profile changed; stopping previous session");
													await session.DisposeAsync();
												}
												// The command-local profile is cleared below the switch. Capture
												// immutable storage coordinates for the later SASL success callback.
												string credentialAddress = profile.Address;
												int credentialPort = profile.Port;
												session = new IrcSession(profile, bridgeSettings, emitter.EmitAsync, credentials, async () =>
												{
													DiagnosticLog.Write("account_authenticated", "method=sasl");
													if (credentials?.Remember != true) return;
													try { (store ?? new CredentialStore()).Save(credentialAddress, credentialPort, credentials.Account, credentials.Password); }
													catch (Exception credentialError)
													{
														CredentialStore.LogFailure("save", credentialError);
														await emitter.EmitAsync(new[] { "WARNING", "credentials_save_failed", "Signed in, but the password could not be saved." });
													}
												});
												session.Start();
											}
										}
										break;
									}
									case "RESUME":
										if (fields.Length != 1)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "resume_invalid", "RESUME takes no arguments." });
										}
										else if (registration != null)
                                        {
                                            await registration.SnapshotAsync();
                                        }
										else if (session == null)
										{
											await emitter.EmitAsync(new string[2] { "SESSION", "none" });
										}
										else
										{
											await session.EmitResumeSnapshotAsync();
										}
										break;
									case "SEND":
										if (fields.Length != 2)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "send_invalid", "SEND requires one message argument." });
										}
										else if (session == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "not_connected", "No IRC session is active." });
										}
										else
										{
											await session.SendChatAsync(fields[1]);
										}
										break;
									case "SEND_CHANNEL":
										if (fields.Length != 3)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "send_channel_invalid", "SEND_CHANNEL requires a channel and one message argument." });
										}
										else if (session == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "not_connected", "No IRC session is active." });
										}
										else
										{
											await session.SendChannelAsync(fields[1], fields[2]);
										}
										break;
									case "SEND_PRIVATE":
										if (fields.Length != 3)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "send_private_invalid", "SEND_PRIVATE requires a nickname and one message argument." });
										}
										else if (session == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "not_connected", "No IRC session is active." });
										}
										else
										{
											await session.SendPrivateAsync(fields[1], fields[2]);
										}
										break;
									case "SYNC_USERS":
									{
										int num2 = fields.Length;
										if (num2 != 1 && num2 != 2)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "sync_users_invalid", "SYNC_USERS takes an optional channel argument." });
										}
										else if (session == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "not_connected", "No IRC session is active." });
										}
										else if (fields.Length == 2)
										{
											await session.RequestUserSyncAsync(fields[1]);
										}
										else
										{
											await session.RequestUserSyncAsync();
										}
										break;
									}
									case "JOIN_CHANNEL":
									{
										ChannelProfile channel = null;
										string error = "JOIN_CHANNEL requires channel, key, guard and modes.";
										if (fields.Length != 5 || !ConnectionProfile.TryChannel(fields[1], fields[2], fields[3], fields[4], out channel, out error) || (object)channel == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "join_channel_invalid", error });
										}
										else if (session == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "not_connected", "No IRC session is active." });
										}
										else
										{
											await session.JoinChannelAsync(channel);
										}
										break;
									}
									case "PART_CHANNEL":
										if (fields.Length != 2 || !ConnectionProfile.IsValidChannel(fields[1]))
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "part_channel_invalid", "PART_CHANNEL requires one valid channel argument." });
										}
										else if (session == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "not_connected", "No IRC session is active." });
										}
										else
										{
											await session.PartChannelAsync(fields[1]);
										}
										break;
									case "REMOVE_CHANNEL":
										if (fields.Length != 2 || !ConnectionProfile.IsValidChannel(fields[1]))
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "remove_channel_invalid", "REMOVE_CHANNEL requires one valid channel argument." });
										}
										else if (session == null)
										{
											await emitter.EmitAsync(new string[3] { "ERROR", "not_connected", "No IRC session is active." });
										}
										else
										{
											await session.RemoveChannelAsync(fields[1]);
										}
										break;
									case "SET_PRESENCE":
										if (fields.Length == 2)
										{
											string text3 = fields[1];
											if (text3 == "online" || text3 == "away")
											{
												if (session == null)
												{
													await emitter.EmitAsync(new string[3] { "ERROR", "not_connected", "No IRC session is active." });
												}
												else
												{
													await session.SetPresenceAsync(fields[1] == "away");
												}
												break;
											}
										}
										await emitter.EmitAsync(new string[3] { "ERROR", "set_presence_invalid", "SET_PRESENCE requires online or away." });
										break;
									case "DISCONNECT":
										DiagnosticLog.Write("manual_disconnect");
										if (registration != null) { await registration.DisposeAsync(); registration = null; }
										if (session != null)
										{
											await session.DisposeAsync();
											session = null;
										}
										await emitter.EmitAsync(new string[3] { "STATE", "stopped", "Disconnected by game." });
										break;
									case "PING":
										await emitter.EmitAsync(new string[2]
										{
											"PONG",
											DateTimeOffset.UtcNow.ToUnixTimeMilliseconds().ToString()
										});
										break;
									case "QUIT":
										DiagnosticLog.Write("game_quit");
										if (registration != null) { await registration.DisposeAsync(); registration = null; }
										if (session != null)
										{
											await session.DisposeAsync();
											session = null;
										}
										quit = true;
										break;
									default:
										await emitter.EmitAsync(new string[3] { "ERROR", "command_unknown", "Unknown IPC command." });
										break;
									}
									profile = null;
								}
								finally
								{
									sessionLock.Release();
								}
								if (quit)
								{
									lifetime.Cancel();
									break;
								}
							}
						}
					}
				}
				finally
				{
					await emitter.DetachAsync(num);
					DiagnosticLog.Write("ipc_detach", $"client={num}");
					if (!options.ParentProcessId.HasValue)
					{
						lifetime.Cancel();
					}
				}
			}
		}
	}
}
