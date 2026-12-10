# Sends the traffic of coding agents and network dev tools (the
# routedPackages list in settings.nix) through one local proxy, agent-proxy,
# whose upstream can be switched at runtime with `agent-proxy set`.
#
# Those tools run with `agentnet` as their primary group (see agent-net in
# common.nix). The firewall below redirects every TCP connection from that
# group to a public address into agent-proxy and rejects everything else
# (UDP/QUIC, public IPv6). So a tool that ignores the proxy variables still
# goes through the proxy, and if agent-proxy or its upstream is down, agent
# traffic fails instead of going out directly. `agent-direct CMD` (also in
# common.nix) is the deliberate way out, for what has to exit directly.
#
# This file is the system half (group, firewall, command wrappers); home.nix
# is the user half (the proxy service and the `agent-proxy` command).
#
# To remove: drop the import from configuration.nix and delete this
# directory. Switching stops the firewall unit, which deletes its table.
{ config, lib, pkgs, username, ... }:
let
	ap = import ./common.nix { inherit lib pkgs; };
	inherit (ap) settings;

	gid = toString settings.gid;

	guardRules = pkgs.writeText "agent-proxy-guard.nft" ''
		# Creating and deleting first makes loading replace the table atomically.
		table inet agentnet
		delete table inet agentnet

		table inet agentnet {
			set bypass4 {
				type ipv4_addr
				flags interval
				elements = { ${lib.concatStringsSep ", " settings.bypass4} }
			}

			set bypass6 {
				type ipv6_addr
				flags interval
				elements = { ${lib.concatStringsSep ", " settings.bypass6} }
			}

			chain to_proxy {
				# The first chain to NAT a connection wins, so run ahead of other
				# NAT rules (Docker, Throne's TUN mode).
				type nat hook output priority dstnat - 10; policy accept;
				meta skgid ${gid} meta l4proto tcp ip daddr != @bypass4 tcp dport { 80, 443 } redirect to :${toString settings.webRedirectPort}
				meta skgid ${gid} meta l4proto tcp ip daddr != @bypass4 redirect to :${toString settings.tcpRedirectPort}
			}

			chain guard {
				type filter hook output priority filter - 10; policy accept;
				# Only a positive match jumps: packets the kernel sends without a
				# full socket (SYN-ACKs, resets) have no group at all.
				meta skgid ${gid} jump agent_out
			}

			chain agent_out {
				# Redirected connections land here as loopback.
				oifname "lo" accept
				ip daddr @bypass4 accept
				ip6 daddr @bypass6 accept
				counter reject with icmpx admin-prohibited
			}
		}
	'';

	installed = config.home-manager.users.${username}.home.packages
		++ config.environment.systemPackages;
	routed = lib.unique (builtins.filter
		(pkg: builtins.elem (lib.getName pkg) settings.routedPackages)
		installed);
in
{
	users.groups.${settings.group} = {
		inherit (settings) gid;
		# Membership only lets `sg` switch to the group without a password. In
		# a normal session it's a supplementary group, which the firewall
		# ignores: it matches the primary group.
		members = [ username ];
	};

	# Its own unit rather than networking.nftables, whose module warns that it
	# gets in the way of Docker's iptables rules. This only touches its table.
	systemd.services.agent-proxy-guard = {
		description = "Firewall keeping agent traffic on agent-proxy";
		wantedBy = [ "multi-user.target" ];
		# A rebuild reloads the rules in place instead of stopping the unit,
		# which would leave agents unguarded between stop and start.
		reloadIfChanged = true;
		serviceConfig = {
			Type = "oneshot";
			RemainAfterExit = true;
			ExecStart = "${pkgs.nftables}/bin/nft -f ${guardRules}";
			ExecReload = "${pkgs.nftables}/bin/nft -f ${guardRules}";
			ExecStop = "${pkgs.nftables}/bin/nft delete table inet agentnet";
		};
	};

	# The user profile comes before the system one on PATH, and hiPrio beats
	# Home Manager's copies inside it, so these shadow both kinds of install.
	# Desktop entries that run e.g. `Exec=t3code` pick them up the same way.
	# pi isn't otherwise installed through Nix, so this adds the nixpkgs build;
	# a pi from `npm i -g` earlier on PATH still wins over it.
	users.users.${username}.packages =
		map ap.wrapPackage (routed ++ [ pkgs.pi-coding-agent ]);

	home-manager.users.${username}.imports = [ ./home.nix ];
}
