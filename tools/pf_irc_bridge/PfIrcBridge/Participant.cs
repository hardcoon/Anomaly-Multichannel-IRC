using System;

namespace PfIrcBridge;

internal sealed class Participant
{
	public string Nick { get; set; } = string.Empty;

	public string UserHost { get; set; } = string.Empty;

	public string Account { get; set; } = string.Empty;

	public Guid? InstallId { get; set; }

	public bool Away { get; set; }

	public string Identity(string network)
	{
		Guid? installId = InstallId;
		if (installId.HasValue)
		{
			return "install:" + installId.GetValueOrDefault().ToString("D");
		}
		if (!string.IsNullOrWhiteSpace(Account) && Account != "*")
		{
			return "account:" + network.ToLowerInvariant() + ":" + Account.ToLowerInvariant();
		}
		if (!string.IsNullOrWhiteSpace(UserHost))
		{
			return IdentityHelper.HostHash(UserHost);
		}
		return "nick:" + Nick.ToLowerInvariant();
	}
}
