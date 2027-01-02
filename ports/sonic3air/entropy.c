// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// Random numbers for mbedTLS, from the console's generator. libraries.sh puts it into mbedTLS's library.
#include <mbedtls/platform.h>
#include <stdlib.h>

int mbedtls_platform_get_entropy(psa_driver_get_entropy_flags_t flags, size_t *estimate_bits, unsigned char *output, size_t output_size)
{
  if(flags != PSA_DRIVER_GET_ENTROPY_FLAGS_NONE)
    return PSA_ERROR_NOT_SUPPORTED;
  arc4random_buf(output, output_size);
  *estimate_bits = 8 * output_size;
  return 0;
}
