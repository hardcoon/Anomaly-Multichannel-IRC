using System;

namespace PfIrcBridge;

internal sealed class PermanentIrcException : Exception
{
	public string Code { get; }

	public PermanentIrcException(string code, string message)
		: base(message)
	{
		Code = code;
	}
}
