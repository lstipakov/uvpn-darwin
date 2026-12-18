// SPDX-License-Identifier: MPL-2.0
/* The stub provider's native side: the OpenSSL uvpn links, by name */
#include <openssl/crypto.h>

#include "stub.h"

const char *stub_openssl(void)
{
	return OpenSSL_version(OPENSSL_VERSION);
}
