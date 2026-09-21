namespace PfIrcBridge;

internal static class IdentityHelper
{
	public static string HostHash(string userHost)
	{
		return Identity.HostHash(userHost);
	}
}
