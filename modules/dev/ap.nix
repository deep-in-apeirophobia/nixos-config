{ inputs, pkgs, ... }:
{
	# The agent-platform CLI. Its API key is read at runtime from
	# ~/.config/agent-platform/ap.env.
	home.packages = [
		inputs.silkroad.packages.${pkgs.stdenv.hostPlatform.system}.ap
	];
}
