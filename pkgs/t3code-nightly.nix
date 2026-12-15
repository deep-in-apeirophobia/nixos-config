# T3 Code, built from the upstream nightly AppImage release artifacts.
#
# Upstream publishes no rolling "latest nightly" tag or URL, so the newest
# nightly is pinned in t3code-nightly.json. Bump it with
# ./pkgs/update-t3code-nightly.sh, which reads the GitHub releases API and
# records the version, URL and the sha256 digest GitHub reports for the asset.
{ lib, appimageTools, fetchurl, makeWrapper }:

let
	pname = "t3code";

	pin = lib.importJSON ./t3code-nightly.json;

	inherit (pin) version;

	src = fetchurl { inherit (pin) url sha256; };

	contents = appimageTools.extract { inherit pname version src; };
in
appimageTools.wrapType2 {
	inherit pname version src;

	extraInstallCommands = ''
		install -Dm444 ${contents}/${pname}.desktop -t $out/share/applications
		substituteInPlace $out/share/applications/${pname}.desktop \
			--replace-fail 'Exec=AppRun' 'Exec=${pname}'
		cp -r ${contents}/usr/share/icons $out/share/icons

		# Electron only picks a keyring backend for desktops it recognises, and
		# Hyprland is not one of them: without this it falls back to the
		# unencrypted `basic_text` store even with gnome-keyring running.
		source "${makeWrapper}/nix-support/setup-hook"
		wrapProgram $out/bin/${pname} \
			--add-flags "--password-store=gnome-libsecret"
	'';

	meta = {
		description = "Minimal web GUI for coding agents (nightly build)";
		homepage = "https://t3.codes";
		downloadPage = pin.page;
		license = lib.licenses.mit;
		mainProgram = pname;
		platforms = [ "x86_64-linux" ];
		sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
	};
}
