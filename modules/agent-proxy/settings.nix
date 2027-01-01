# Knobs for the agent proxy. The upstream itself is runtime state
# (~/.config/agent-proxy/upstream, written by `agent-proxy set`); the default
# below is only what applies while that file doesn't exist.
{
	group = "agentnet";
	gid = 2400;

	# Agents' HTTP(S)_PROXY points here. It has to be a plain HTTP proxy:
	# Claude Code, Bun (opencode) and Node don't support SOCKS proxies.
	proxyPort = 18080;
	# The firewall sends every other outbound TCP connection from the agent
	# group to one of these. Web traffic (ports 80 and 443) gets its hostname
	# read from the TLS handshake or HTTP request, so the upstream still
	# resolves the name. Everything else (SSH, databases, mail) is forwarded
	# by IP: sniffing can't identify it and would stall protocols where the
	# server speaks first.
	webRedirectPort = 18081;
	tcpRedirectPort = 18082;

	defaultUpstream = "http://127.0.0.1:2080";

	# Packages whose commands always run through agent-net, matched by package
	# name against everything the config installs (Home Manager and system
	# packages). Names that aren't installed are ignored, so the AWS CLI is
	# covered from the day it's added.
	routedPackages = [
		# Coding agents, and T3 Code, which starts them.
		"claude-code"
		"codex"
		"opencode"
		"t3code"

		# Cloud and infra CLIs. Ansible's SSH connections go through the proxy
		# too, so servers see the proxy's address.
		"doctl"
		"kubectl"
		"helm"
		"ansible-core"
		"gh"
		"awscli"
		"awscli2"

		# Editors with built-in agents (Copilot, Zed's agent panel) and their
		# terminals, and the Bruno API client.
		"vscode"
		"zed-editor"
		"bruno"
	];

	# Agents that start without the real display, so the apps they open don't
	# land on the desktop. They use `agent-screen` instead (../agent-screen);
	# `agent-screen real CMD` is the deliberate way back. Only the agents
	# themselves: T3 Code and the editors above need the display.
	hideDisplayPackages = [
		"claude-code"
		"codex"
		"opencode"
		"pi-coding-agent"
	];

	# Names `agent-proxy set` accepts in place of a URL.
	presets = {
		throne = "http://127.0.0.1:2080";
		tor = "socks5://127.0.0.1:9050";
		torbrowser = "socks5://127.0.0.1:9150";
		tunnel = "socks5://127.0.0.1:1112";
	};

	# Destinations agents reach directly: loopback, LAN, Docker and libvirt
	# bridges, and the tailnet (MagicDNS on 100.100.100.100 included).
	bypass4 = [
		"127.0.0.0/8"
		"10.0.0.0/8"
		"100.64.0.0/10"
		"169.254.0.0/16"
		"172.16.0.0/12"
		"192.168.0.0/16"
	];
	bypass6 = [
		"::1/128"
		"fc00::/7"
		"fe80::/10"
	];
}
