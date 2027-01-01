{ nixpkgs, conf, config, lib, pkgs, hostname, username, ...}: 
{
	nixpkgs.config.allowUnfree = true;

	imports = [
		./hardware-configuration.nix
		./modules/proxychains.nix
		./modules/agent-proxy

		# ./modules/gaming.nix

		./services/tor.nix
		./services/udisks2.nix

		./services/tailscale.nix
		./modules/zswap.nix
	];

	nix.settings = {
		###################
		# bad conneciton  #
		###################
		# Add nix mirrors
		substituters = [
			"https://cache.nixos.org"
			"https://nix-community.cachix.org"
			"https://cache.nixos.org?priority=10"
			"https://mirrors.tuna.tsinghua.edu.cn/nix-channels/store"  # China mirror
			"https://mirrors.ustc.edu.cn/nix-channels/store"           # Another China mirror
		]; 
		connect-timeout = 30;        # Default is often too low
		stalled-download-timeout = 90;

		# Retry settings
		# "auto" and 0 allowed 16 builds of 16 threads each.
		max-jobs = 4;
		cores = 8;

		# Download settings
		http-connections = 4;        # Reduce parallel connections if unstable
		# max-substitution-jobs = 2;   # Limit concurrent downloads

		# Keep failed downloads for resume (if supported)
		keep-failed = false;

		# download-redirect-executable = true;

		fallback = true;             # Build from source if substituter fails
		# max-build-jobs = 4;          # Adjust based on your CPU

		# proxy = "http://your-proxy:port";
		###################

		auto-optimise-store = true;
		eval-cache = true; # for direnv

		experimental-features = ["nix-command" "flakes"];
	};
	nix.optimise = {
		# automatic = true;
		automatic = false;
	};
	nix.gc = {
		automatic = false;
		dates = "weekly";
		options = "--delete-older-than 90d";
	};

	###################
	# bad conneciton  #
	###################
	systemd.services.nix-daemon.serviceConfig = {
		LimitNOFILE = 65536;
		TimeoutStartSec = "infinity";
		Slice = "nixbuild.slice";
	};
	###################

	# Builds run inside nix-daemon's cgroup. Give them their own slice so that a
	# big compile yields the CPU to the desktop and to running agents, and runs
	# out of memory on its own: the kernel then kills a compiler, not an agent.
	# The swap limit matters too, or a build could fill swap for everyone.
	systemd.slices.nixbuild.sliceConfig = {
		CPUWeight = 20;
		MemoryMax = "60%";
		MemorySwapMax = "8G";
	};

	# boot.loader.grub.enable = true;
	# boot.loader.grub.useOSProber = true;
	boot.loader.systemd-boot.enable = true;
	boot.loader.efi.canTouchEfiVariables = true;
	# boot.loader.systemd-boot.edk2-uefi-shell.enable = true;	
	boot.loader.systemd-boot.windows = {
		"Windows" = {
			efiDeviceHandle = "HD0b";
		};
	};
	boot.plymouth.enable = true;

	# Increase max_file watches, otherwise yarn errors
	boot.kernel.sysctl = {
    "fs.inotify.max_user_watches" = 1048576;
    "fs.inotify.max_user_instances" = 8192;
    "fs.inotify.max_queued_events" = 65536;	
	};

	# ZFS config
	# boot.kernelPackages = latestKernelPackage;
	boot.supportedFilesystems = [ "zfs" ];
	boot.zfs.devNodes = "/dev/disk/by-partuuid";
	boot.zfs.forceImportRoot = false;
	boot.zfs.extraPools = [ "zpool" ];
	# fileSystems."/".options = [ "zfsutil" ];
	fileSystems."/".neededForBoot = true;
	# fileSystems."/nix".options = [ "zfsutil" ];
	fileSystems."/nix".neededForBoot = true;
	# fileSystems."/home".options = [ "zfsutil" ];
	# fileSystems."/var".options = [ "zfsutil" ];

	services.zfs.autoScrub.enable = true;
	services.zfs.trim.enable = true;

	services.xserver.videoDrivers = [ "nvidia" ];
	hardware.nvidia.powerManagement.enable = true;
	hardware.nvidia.open = true;
	# hardware.opengl.enable = true;
	hardware.graphics.enable = true;
	# hardware.opengl = {
	# 	enable = true;
	# };
	# programs.steam = {
	# 	enable = true;
	# 	remotePlay.openFirewall = true;
	# 	dedicatedServer.openFirewall = true;
	# };

	networking.hostId = "1592fec2";
	networking.hostName = hostname;

	networking.networkmanager = {
		enable = true;
		plugins = [
			pkgs.networkmanager-l2tp
			pkgs.networkmanager-openvpn
			pkgs.networkmanager-openconnect

			pkgs.networkmanager-strongswan
		];
	};
  services.xl2tpd.enable = true;

	services.pulseaudio.enable = false;
	security.rtkit.enable = true;
	services.pipewire = {
		enable = true;
		alsa.enable = true;
		alsa.support32Bit = true;
		pulse.enable = true;
		wireplumber.enable = true;
		jack.enable = true;
	};

	services.upower.enable = true;

	# Closing the lid always suspends, even while something holds a sleep
	# inhibitor (a running T3 Code task only holds off *idle* suspend).
	# hypridle locks the session before the machine goes down. With an
	# external monitor attached the lid is left to Hyprland, which just turns
	# the laptop panel off. Not hibernate: hibernating with a ZFS root is
	# unsafe (boot.zfs.unsafeAllowHibernation).
	services.logind.settings.Login = {
		HandleLidSwitch = "suspend";
		HandleLidSwitchExternalPower = "suspend";
		HandleLidSwitchDocked = "ignore";
		LidSwitchIgnoreInhibited = "yes";
	};

	# Keep interactive media responsive when builds saturate the machine.
	services.ananicy = {
		enable = true;
		package = pkgs.ananicy-cpp;
		rulesProvider = pkgs.ananicy-rules-cachyos;
		extraTypes = [{
			type = "realtime-media";
			nice = -10;
			ioclass = "best-effort";
			ionice = 0;
		}];
		extraRules = map (name: {
			inherit name;
			type = "realtime-media";
		}) [ "vlc" "mpv" "audacity" ];
	};

	services.printing.enable = true;

	xdg.portal = {
		enable = true;
		# programs.hyprland adds its own xdg-desktop-portal-hyprland, built
		# against the module's Hyprland. Listing pkgs' copy as well puts two
		# different builds of the same user unit into the system.
		extraPortals = with pkgs; [
			xdg-desktop-portal-gtk
		];
		config.hyprland = {
			default = [ "hyprland" "gtk" ];
			"org.freedesktop.impl.portal.FileChooser" = [ "gtk" ];
			"org.freedesktop.impl.portal.Secret" = [ "gnome-keyring" ];
		};
	};
	programs.hyprland.enable = true;
	programs.dconf.enable = true;

	# Secret Service (org.freedesktop.secrets) for libsecret clients. There is
	# no display manager: Hyprland is started from a TTY, so the `login` PAM
	# service is the one that unlocks the keyring with the login password.
	services.gnome.gnome-keyring.enable = true;
	security.pam.services.login.enableGnomeKeyring = true;
	programs.seahorse.enable = true;
	# Enabling the keyring also turns on GCR's SSH agent, which would compete
	# with gpg-agent (programs.gnupg.agent.enableSSHSupport) for SSH_AUTH_SOCK.
	services.gnome.gcr-ssh-agent.enable = false;

	fonts.packages = with pkgs; [
		# vazir-fonts # persian
		vazirmatn # persian
		noto-fonts
		noto-fonts-cjk-sans
		noto-fonts-color-emoji
		liberation_ttf
		fira-code
		nerd-fonts.fira-code
		nerd-fonts.jetbrains-mono
		nerd-fonts.noto
		nerd-fonts.mononoki
		nerd-fonts.fantasque-sans-mono
	];

	programs.fish = {
		enable = true;
		interactiveShellInit = ''
			fish_vi_key_bindings
			'';
	};
	users.users.${username} = {
		isNormalUser = true;
		extraGroups = [ "wheel" "docker" "wireshark" "libvirtd" "kvm" "dialout" "video" ];

		shell = pkgs.fish;

	};


	services.openssh.enable = true;
	services.power-profiles-daemon.enable = true;
	services.blueman.enable = true;
	hardware.bluetooth.enable = true;
	programs.wireshark.enable = true;
	virtualisation.docker.enable = true;
	virtualisation.libvirtd.enable = true;
	programs.virt-manager.enable = true;
	programs.mtr.enable = true;
	programs.gnupg.agent = {
		enable = true;
		enableSSHSupport = true;
	};

	nixpkgs.config.chromium.commandLineArgs = "--enable-features=UseOzonePlatform --ozone-platform=wayland";

	programs.firefox = {
    enable = true;
    preferences = {
      "widget.use-xdg-desktop-portal.file-picker" = 1;
    };
  };
	programs.chromium = {
    enable = true;
  };

	environment.systemPackages = with pkgs; [
		# for unstable connections
		aria2

		kitty
		vim
		# neovim
		docker
		qemu_kvm
		virtiofsd
		libvirt
		dnsmasq
		bridge-utils

		vlc

		wget
		curl
		openssl

		git

		gnutar

		btop
		tree
		file
		unzip
		pciutils
		usbutils
		lsof
		killall
		tmux
		
		ntfs3g
		parted
		gptfdisk

		smartmontools
		lm_sensors

		nix-index
		nh

		gcc
		gnumake
		python3
		nodejs_22

		home-manager

		# FS
		ntfs3g          # FUSE driver with full read/write support
    ntfsprogs       # Additional NTFS utilities (mkntfs, ntfsfix, etc.)
    # HFS+ tools  
    hfsprogs        # HFS+ filesystem utilities (mkfs.hfsplus, fsck.hfsplus)
    # APFS tools
    apfs-fuse

		networkmanagerapplet
		# L2TP/PPP
		ppp
	];
	
	programs.direnv = {
		enable = true;
		enableBashIntegration = true; # Needed if you use Bash
		enableZshIntegration = true;  # Needed if you use Zsh
		nix-direnv.enable = true;
	};

	# Arduino
	services.udev.packages = with pkgs; [
		platformio-core.udev
		openocd
	];

	# nekoray/throne
	programs.throne = {
		enable = true;
		tunMode.enable = true;
	};

#	services.tailscale = {
# 		enable = true;
#	 };

	# Maybe change?
	networking.firewall.enable = false;
	# networking.firewall = rec {
	# 	allowedTCPPortRanges = [ { from = 1714; to = 1764; } ];
	# 	allowedUDPPortRanges = allowedTCPPortRanges;
	#   trustedInterfaces = [ config.services.tailscale.interfaceName ];
  #   allowedUDPPorts = [ config.services.tailscale.port ];
	# };

	security.pki.caCertificateBlacklist = [
		"Comodo AAA Services root"
	];

	system.stateVersion = "25.11";
}
