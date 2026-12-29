{ ... }:
{
	# cache.nixos.org does not carry CUDA builds (unfree), so ollama-cuda used to
	# compile here on every nixpkgs bump: about 95 minutes on all 16 cores, and
	# enough memory to get running agents OOM-killed. This is the NixOS CUDA
	# team's cache: https://wiki.nixos.org/wiki/CUDA
	nix.settings = {
		substituters = [ "https://cache.nixos-cuda.org" ];
		trusted-public-keys = [
			"cache.nixos-cuda.org:74DUi4Ye579gUqzH4ziL9IyiJBlDpMRn9MBN8oNan9M="
		];
	};
}
