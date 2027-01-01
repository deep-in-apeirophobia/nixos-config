{ config, pkgs, ... }:
{
	home.packages = with pkgs; [
		# What plain `python3` can import. Listing python3Packages.* on their own
		# only installs their commands.
		(python3.withPackages (ps: with ps; [
			pillow
			pyyaml
			numpy
			requests
		]))
		python3Packages.pip
		python3Packages.virtualenv
		python3Packages.debugpy
		python3Packages.jupyterlab
		(pipx.overridePythonAttrs (old: { doCheck = false; })) # pipx
		poetry
		uv
		ruff
		black
		isort
		mypy
		pyright
	];
}
