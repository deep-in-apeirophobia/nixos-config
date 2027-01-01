{ ... }:
{
	# Compress pages on their way to swap and keep them in RAM, so most swap-ins
	# are a decompression instead of a disk read. The coldest pages still go to
	# the swap partition, which is why this is zswap and not zram: zram in front
	# of a disk swap fills up with old pages and sends the newer ones to disk.
	boot.zswap = {
		enable = true;
		compressor = "zstd";
		maxPoolPercent = 20;
	};
}
