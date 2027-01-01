# Happ (https://happ.su), a proprietary Xray client, repacked from upstream's
# .deb with its bundled Qt, xray and sing-box. The GUI connects through the happd
# daemon, which modules/happ.nix sets up.
#
# To update, take the version and the sha256 digest of Happ.linux.x64.deb from
# https://github.com/Happ-proxy/happ-desktop/releases/latest
{
	lib,
	stdenv,
	fetchurl,
	dpkg,
	autoPatchelfHook,
	makeWrapper,
	dbus,
	e2fsprogs,
	fontconfig,
	freetype,
	libdrm,
	libglvnd,
	libgpg-error,
	libx11,
	libxkbcommon,
	openssl,
	wayland,
	xkeyboard_config,
	zlib,
}:

stdenv.mkDerivation (finalAttrs: {
	pname = "happ";
	version = "4.8.17";

	src = fetchurl {
		url = "https://github.com/Happ-proxy/happ-desktop/releases/download/${finalAttrs.version}/Happ.linux.x64.deb";
		sha256 = "d37d5f4b5206d2fcdaa4bdb23f2d59099407259267c743c0b6a93c87b9a70b4b";
	};

	nativeBuildInputs = [ dpkg autoPatchelfHook makeWrapper ];

	buildInputs = [
		stdenv.cc.cc.lib
		dbus
		e2fsprogs # libcom_err
		fontconfig
		freetype
		libdrm
		libglvnd
		libgpg-error
		libx11
		libxkbcommon
		openssl
		wayland
		zlib
	];

	# Only wanted by the plugin for the long-dead wl_shell protocol.
	autoPatchelfIgnoreMissingDeps = [ "libQt6WlShellIntegration.so.6" ];

	# Qt opens OpenSSL and the GL libraries at runtime.
	appendRunpaths = [ (lib.makeLibraryPath [ libglvnd openssl ]) ];

	installPhase = ''
		runHook preInstall

		mkdir -p $out/bin
		cp -r opt usr/share $out/

		# Wrappers live outside opt/ so the real binaries keep their names:
		# Happ finds its cores and Qt files relative to its own executable.
		# The session's QT_PLUGIN_PATH holds plugins for a different Qt build.
		makeWrapper $out/opt/happ/bin/Happ $out/bin/happ \
			--unset QT_PLUGIN_PATH \
			--set-default XKB_CONFIG_ROOT ${xkeyboard_config}/share/X11/xkb
		ln -s $out/opt/happ/bin/happd $out/bin/happd

		# Upstream doesn't register the happ:// links that providers use for
		# "add to Happ" buttons, though the app accepts them.
		substituteInPlace $out/share/applications/Happ.desktop \
			--replace-fail 'Exec=/opt/happ/bin/Happ %f' 'Exec=happ %u' \
			--replace-fail 'MimeType=' 'MimeType=x-scheme-handler/happ;'

		runHook postInstall
	'';

	meta = {
		description = "Xray proxy client with subscriptions and TUN mode";
		homepage = "https://happ.su";
		downloadPage = "https://github.com/Happ-proxy/happ-desktop/releases";
		license = lib.licenses.unfree;
		mainProgram = "happ";
		platforms = [ "x86_64-linux" ];
		sourceProvenance = [ lib.sourceTypes.binaryNativeCode ];
	};
})
