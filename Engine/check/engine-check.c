// SPDX-License-Identifier: MPL-2.0
/*
 * engine-check: link the engine as an app does and run it a little
 *
 * Usage:  engine-check GOOD BAD
 *   GOOD  a valid config: uvpn_check_config() takes it, loading its
 *         certificate, key and tls-crypt key through OpenSSL
 *   BAD   one it must refuse, with a reason
 * libdco's packet interface must refuse a packet with no engine running.
 *
 * Copyright (C) 2026 Clavenza Srl
 * Author: Antonio Quartulli <antonio@clavenza.it>
 */
#include <errno.h>
#include <stdio.h>

#include "libdco.h"
#include "uvpn.h"

int main(int argc, char **argv)
{
	static const uint8_t pkt[20] = { 0x45 };
	char out[2048];
	int ret;

	if (argc != 3) {
		fprintf(stderr, "usage: %s GOOD BAD\n", argv[0]);
		return 2;
	}
	if (uvpn_check_config(argv[1], out, sizeof(out)) != 0) {
		fprintf(stderr, "engine-check: %s refused:\n%s", argv[1], out);
		return 1;
	}
	if (uvpn_check_config(argv[2], out, sizeof(out)) == 0 || !out[0]) {
		fprintf(stderr, "engine-check: %s taken\n", argv[2]);
		return 1;
	}
	printf("engine-check: %s refused: %s", argv[2], out);
	ret = ldco_userspace_tx(pkt, sizeof(pkt));
	if (ret != -ENODEV) {
		fprintf(stderr, "engine-check: tx with no engine: %d\n", ret);
		return 1;
	}
	printf("engine-check: ok (API %d)\n", UVPN_API_VERSION);
	return 0;
}
