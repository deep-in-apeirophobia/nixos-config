# User half of the agent proxy (see default.nix): the agent-proxy service
# and the `agent-proxy` command.
{ lib, pkgs, ... }:
let
	ap = import ./common.nix { inherit lib pkgs; };
	inherit (ap) settings;

	presetNames = lib.concatStringsSep ", " (lib.attrNames settings.presets);
	presetCases = lib.concatStringsSep "\n" (lib.mapAttrsToList
		(name: url: "${name}) url=${lib.escapeShellArg url} ;;")
		settings.presets);

	agentProxy = pkgs.writeShellApplication {
		name = "agent-proxy";
		runtimeInputs = with pkgs; [ coreutils gawk gnugrep procps systemd ];
		text = ''
			file=$HOME/.config/agent-proxy/upstream
			gid=${toString settings.gid}

			usage() {
				cat >&2 <<-EOF
				usage: agent-proxy [status]         upstream, and whether the proxy and firewall are up
				       agent-proxy set URL|PRESET   switch the upstream (presets: ${presetNames})
				       agent-proxy check            where agent traffic exits, with and without the proxy variables
				       agent-proxy doctor           look for tools that would run outside agent-net
				       agent-proxy log              follow the proxy's connection log
				EOF
				exit 2
			}

			upstream() {
				local line=""
				if [[ -f $file ]]; then
					line=$(grep -m1 -vE '^[[:space:]]*(#|$)' "$file" | tr -d '[:space:]' || true)
				fi
				echo "''${line:-${settings.defaultUpstream}}"
			}

			status() {
				echo "upstream:  $(upstream)"
				echo "proxy:     $(systemctl --user is-active agent-proxy.service || true)"
				echo "firewall:  $(systemctl is-active agent-proxy-guard.service || true)"
			}

			# Prints "<country> <ip>" for where a request through agent-net exits.
			trace() {
				${lib.getExe ap.agentNet} ${lib.getExe pkgs.curl} -sS -m 15 "$@" \
					https://www.cloudflare.com/cdn-cgi/trace \
					| awk -F= '$1 == "ip" { ip = $2 } $1 == "loc" { loc = $2 } END { if (!loc) exit 1; print loc, ip }'
			}

			case ''${1:-status} in
				status)
					status
					;;

				set)
					(( $# == 2 )) || usage
					case $2 in
						${presetCases}
						*) url=$2 ;;
					esac
					if [[ $url != *://* ]]; then
						echo "agent-proxy: expected a preset (${presetNames}) or a URL like socks5://127.0.0.1:1080" >&2
						exit 2
					fi
					before=$(systemctl --user show -P ExecMainStartTimestampMonotonic agent-proxy.service)
					mkdir -p "$(dirname "$file")"
					printf '%s\n' "$url" > "$file.tmp"
					mv "$file.tmp" "$file"
					# The path unit restarts agent-proxy on the change. Wait for that
					# so a `check` straight after already sees the new upstream.
					for _ in {1..50}; do
						now=$(systemctl --user show -P ExecMainStartTimestampMonotonic agent-proxy.service)
						[[ $now != "$before" ]] && break
						sleep 0.1
					done
					status
					;;

				check)
					via=$(trace) || via="no connection"
					# --noproxy makes curl connect directly, the way a tool that
					# ignores the proxy variables would; the firewall should still
					# push it through the proxy.
					forced=$(trace --noproxy '*') || forced="no connection"
					# Other protocols take the firewall's other path. Reading
					# GitHub's SSH banner exercises it the way `git push` does.
					# shellcheck disable=SC2016 # expanded by the inner bash
					ssh=$(timeout 20 ${lib.getExe ap.agentNet} ${lib.getExe pkgs.bash} -c \
						'exec 3<>/dev/tcp/github.com/22 && head -c 7 <&3' 2>/dev/null) || true
					if [[ $ssh == SSH-2.0 ]]; then ssh=ok; else ssh="no connection"; fi
					echo "with the proxy variables:   $via"
					echo "ignoring them:              $forced"
					echo "SSH (github.com:22):        $ssh"
					if [[ $via == "no connection" ]]; then
						echo "Agent traffic can't get out. Check \`agent-proxy\` and that the upstream is running." >&2
						exit 1
					fi
					if [[ $forced != "$via" ]]; then
						echo "LEAK: traffic that ignores the proxy variables doesn't go through the proxy. Is agent-proxy-guard.service running?" >&2
						exit 1
					fi
					if [[ $ssh != ok ]]; then
						echo "Non-web TCP (SSH, git over SSH) can't get out. Check \`agent-proxy log\`." >&2
						exit 1
					fi
					;;

				doctor)
					problems=0

					if ! systemctl is-active --quiet agent-proxy-guard.service; then
						echo "DOWN       agent-proxy-guard.service (the firewall)"
						problems=1
					fi
					if ! systemctl --user is-active --quiet agent-proxy.service; then
						echo "DOWN       agent-proxy.service (the proxy)"
						problems=1
					fi

					wrapped=0
					for wrapper in /etc/profiles/per-user/"$(id -un)"/bin/*; do
						[[ $(readlink -f "$wrapper") == *-via-agent-net/bin/* ]] || continue
						cmd=''${wrapper##*/}
						path=$(command -v "$cmd" || true)
						if [[ $(readlink -f "$path") == *-via-agent-net/bin/* ]]; then
							wrapped=$((wrapped + 1))
						# A dev shell, or the app's own environment (T3 Code puts its
						# AppImage directory first), only shadows it there.
						elif [[ $path != /nix/store/* ]]; then
							echo "SHADOWED   $cmd -> $path comes first on PATH and runs outside agent-net"
							problems=1
						fi
					done
					echo "ok         $wrapped commands go through agent-net"

					while read -r count comm; do
						echo "OUTSIDE    $comm ($count processes) started outside agent-net, restart it"
						problems=1
					done < <(ps -eo egid=,comm= \
						| awk -v gid="$gid" '$1 != gid && $2 ~ /^\.?(claude|codex|opencode|pi|t3code|code|zed|zed-editor|bruno)(-wrapp(ed)?)?$/ { print $2 }' \
						| sort | uniq -c)

					# The apps write these themselves, pointing at their own binary.
					# Opening one of their links while the app isn't running starts it
					# outside agent-net.
					for entry in "''${XDG_DATA_HOME:-$HOME/.local/share}"/applications/*.desktop; do
						if grep -qsE '^Exec=.*/nix/store/[^ ]*(claude|codex|opencode|t3code)' "$entry"; then
							echo "WARN       $entry starts its app without agent-net"
						fi
					done

					exit "$problems"
					;;

				log)
					exec journalctl --user -u agent-proxy.service -f -o cat
					;;

				# Run by agent-proxy.service.
				serve)
					exec ${lib.getExe pkgs.gost} \
						-L "auto://127.0.0.1:${toString settings.proxyPort}" \
						-L "red://127.0.0.1:${toString settings.webRedirectPort}?sniffing=true&sniffing.fallback=true&sniffing.timeout=1s" \
						-L "red://127.0.0.1:${toString settings.tcpRedirectPort}" \
						-F "$(upstream)"
					;;

				*)
					usage
					;;
			esac
		'';
	};
in
{
	home.packages = [
		ap.agentNet
		ap.agentDirect
		agentProxy
	];

	systemd.user.services.agent-proxy = {
		Unit.Description = "Local proxy all coding-agent traffic goes through";
		Service = {
			ExecStart = "${lib.getExe agentProxy} serve";
			Restart = "always";
			RestartSec = 3;
		};
		Install.WantedBy = [ "default.target" ];
	};

	# Editing the upstream file by hand applies too, not just `agent-proxy set`.
	systemd.user.paths.agent-proxy-upstream = {
		Unit.Description = "Watch the agent-proxy upstream file";
		Path.PathChanged = "%h/.config/agent-proxy/upstream";
		Install.WantedBy = [ "default.target" ];
	};

	systemd.user.services.agent-proxy-upstream = {
		Unit.Description = "Restart agent-proxy on the new upstream";
		Service = {
			Type = "oneshot";
			ExecStart = [
				# A bad URL can leave the unit failed past its restart limit.
				"-${pkgs.systemd}/bin/systemctl --user reset-failed agent-proxy.service"
				"${pkgs.systemd}/bin/systemctl --user restart agent-proxy.service"
			];
		};
	};
}
