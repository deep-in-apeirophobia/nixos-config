# What both halves of the module share: the settings, the `agent-net`
# launcher, and the helper that wraps a package's commands with it.
{ lib, pkgs }:
let
	settings = import ./settings.nix;

	noProxy = lib.concatStringsSep "," (
		[ "localhost" "127.0.0.1" "::1" ".ts.net" ] ++ settings.bypass4 ++ settings.bypass6
	);

	# `agent-net CMD [ARGS...]` runs CMD with the proxy variables pointing at
	# agent-proxy and `agentnet` as its primary group, which is what the
	# firewall keys on. Everything CMD starts inherits both, so wrapping
	# T3 Code covers every agent it spawns.
	agentNet = pkgs.writeShellApplication {
		name = "agent-net";
		text = ''
			if (( $# == 0 )); then
				echo "usage: agent-net COMMAND [ARGS...]" >&2
				exit 2
			fi

			proxy=http://127.0.0.1:${toString settings.proxyPort}
			export HTTP_PROXY=$proxy HTTPS_PROXY=$proxy ALL_PROXY=$proxy
			export http_proxy=$proxy https_proxy=$proxy all_proxy=$proxy
			export NO_PROXY=${noProxy} no_proxy=${noProxy}

			if [[ $(${pkgs.coreutils}/bin/id -g) == ${toString settings.gid} ]]; then
				exec "$@"
			fi

			# sg is setuid, so glibc drops these on the way through. Carry them
			# over so agents started from a dev shell keep working.
			keep=()
			for var in TMPDIR TZDIR LD_LIBRARY_PATH LOCPATH NLSPATH GCONV_PATH; do
				if [[ -v $var ]]; then
					keep+=("$var=''${!var}")
				fi
			done
			exec /run/wrappers/bin/sg ${settings.group} -c \
				"exec $(printf '%q ' ${pkgs.coreutils}/bin/env "''${keep[@]}" "$@")"
		'';
	};

	# `agent-direct CMD [ARGS...]` is the way back out of agent-net: CMD runs
	# as a transient unit of the user's systemd manager, so it gets the login
	# group and no proxy variables. Not sg: agents' sandboxes set
	# no_new_privs, which breaks setuid helpers. It leaves the agent's
	# sandbox along with the proxy, and its traffic exits directly.
	#
	# Commands from routedPackages stay routed: CMD is looked up on the
	# caller's PATH, which finds their agent-net wrappers.
	agentDirect = pkgs.writeShellApplication {
		name = "agent-direct";
		text = ''
			if (( $# == 0 )); then
				echo "usage: agent-direct COMMAND [ARGS...]" >&2
				exit 2
			fi

			unit=agent-direct-$$-$RANDOM
			# Killing systemd-run leaves the unit running, so stop it when the
			# agent cancels or times out.
			trap 'exit 130' INT
			trap 'exit 143' TERM
			trap 'exit 129' HUP
			trap '${pkgs.systemd}/bin/systemctl --user stop "$unit" 2>/dev/null || true' EXIT

			# Backgrounded so the traps can run; the explicit <&0 keeps stdin,
			# which bash otherwise points at /dev/null for background jobs.
			${pkgs.systemd}/bin/systemd-run --user --quiet --wait --collect --pipe --same-dir \
				--unit="$unit" -E PATH="$PATH" -- "$@" <&0 &
			wait $!
		'';
	};
in
{
	inherit settings agentNet agentDirect;

	# A wrapper for every command in PKG that starts it through agent-net.
	# hiPrio wins the bin/ collisions with PKG itself in the same profile, so
	# nothing else in the config has to change. `agent-proxy doctor` finds
	# the wrappers by the -via-agent-net name.
	#
	# Agents in hideDisplayPackages also lose the real display. The session
	# IDs go too: an agent started by another one gets its own screen.
	wrapPackage = pkg: let
		hide = lib.optionalString (builtins.elem (lib.getName pkg) settings.hideDisplayPackages)
			"${pkgs.coreutils}/bin/env -u DISPLAY -u WAYLAND_DISPLAY -u HYPRLAND_INSTANCE_SIGNATURE -u HYPRLAND_CMD -u CODEX_THREAD_ID -u OPENCODE_SESSION_ID ";
	in lib.hiPrio (pkgs.runCommand "${lib.getName pkg}-via-agent-net" { } ''
		mkdir -p $out/bin
		for exe in ${lib.getBin pkg}/bin/*; do
			name=''${exe##*/}
			# Skips makeWrapper's hidden .NAME-wrapped originals.
			if [[ $name == .* || -d $exe || ! -x $exe ]]; then
				continue
			fi
			printf '#!%s\nexec %s %s%s "$@"\n' \
				${pkgs.runtimeShell} ${lib.getExe agentNet} "${hide}" "$exe" > "$out/bin/$name"
			chmod +x "$out/bin/$name"
		done
	'');
}
