# System half of Happ: the root daemon its GUI starts Xray and TUN mode
# through. The app itself is installed in proxies.nix, from the same package.
{ pkgs, ... }:
let
	happ = pkgs.callPackage ../pkgs/happ.nix { };
in
{
	# Happ's device ID (HWID), which providers use to limit devices, comes from
	# this path. Without it Happ makes one up.
	systemd.tmpfiles.rules = [ "L /var/lib/dbus/machine-id - - - - /etc/machine-id" ];

	# Upstream's unit from the .deb, pointed at the store.
	systemd.services.happd = {
		description = "Happ Process Control Daemon";
		after = [ "network.target" ];
		wantedBy = [ "multi-user.target" ];
		path = with pkgs; [ iproute2 iptables procps ];
		serviceConfig = {
			ExecStart = "${happ}/bin/happd";
			# happd exits cleanly when it wants to be restarted.
			Restart = "always";
			RestartSec = 5;
			TimeoutStopSec = 10;
			KillMode = "mixed";
			StateDirectory = "happd";
		};
	};
}
