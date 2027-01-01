# `agent-screen`: a private, invisible screen for each coding agent session,
# so agents can open apps, click and take screenshots without touching the
# desktop. `agent-screen view` watches one.
#
# Each screen is a headless sway in a systemd user unit, started on first use
# and stopped after half an hour without any. It uses the NVIDIA card on the
# charger and the AMD one on battery. agent-screen.py has the details.
#
# Hiding the real display from agents is hideDisplayPackages in
# ../agent-proxy/settings.nix; the skill here tells them what to do instead.
#
# To remove: drop the import from home/atrin.nix, delete this directory and
# empty hideDisplayPackages.
{ lib, pkgs, ... }:
let
	ap = import ../agent-proxy/common.nix { inherit lib pkgs; };

	tools = pkgs.buildEnv {
		name = "agent-screen-tools";
		paths = with pkgs; [ sway-unwrapped xwayland wayvnc tigervnc grim slurp wtype bash dbus systemd coreutils ];
		pathsToLink = [ "/bin" ];
		ignoreCollisions = true;
	};

	agentScreen = pkgs.runCommand "agent-screen" { meta.mainProgram = "agent-screen"; } ''
		install -Dm755 ${./agent-screen.py} $out/bin/agent-screen
		substituteInPlace $out/bin/agent-screen \
			--replace-fail '/usr/bin/env python3' ${lib.getExe pkgs.python3Minimal} \
			--replace-fail @tools@ ${tools} \
			--replace-fail @agentNet@ ${lib.getExe ap.agentNet} \
			--replace-fail @busConf@ ${./bus.conf} \
			--replace-fail @swayConf@ ${./sway.conf}
	'';
in
{
	home.packages = [ agentScreen ];

	# ~/.agents/skills is read by Codex and OpenCode, ~/.claude/skills by Claude Code.
	home.file.".agents/skills/agent-screen".source = ./skill;
	home.file.".claude/skills/agent-screen".source = ./skill;

	# Each screen has two slices, agentscreen-NAME for the compositor and
	# agentscreenapps-NAME for its apps; the files below apply to every NAME, and
	# empty slices go away. The memory caps, per screen and then in total, are on
	# the apps only, so a full screen stays usable.
	xdg.configFile."systemd/user/agentscreenapps-.slice.d/screen.conf".text = ''
		[Unit]
		StopWhenUnneeded=yes

		[Slice]
		MemoryMax=4G
		MemorySwapMax=512M
	'';
	xdg.configFile."systemd/user/agentscreen-.slice.d/screen.conf".text = ''
		[Unit]
		StopWhenUnneeded=yes
	'';
	xdg.configFile."systemd/user/agentscreenapps.slice".text = ''
		[Unit]
		Description=Apps on agents' private screens

		[Slice]
		MemoryMax=8G
		MemorySwapMax=1G
	'';
}
