# The programs agent-screen uses, from this config's nixpkgs:
#   nix build --impure -f env.nix -o env
# galculator is only there as something to try it with.
let
	pkgs = (builtins.getFlake (toString ../..)).inputs.nixpkgs.legacyPackages.x86_64-linux;
in
pkgs.buildEnv {
	name = "agent-screen-env";
	paths = with pkgs; [ sway-unwrapped xwayland wayvnc tigervnc grim wtype galculator ];
	pathsToLink = [ "/bin" ];
	ignoreCollisions = true;
}
