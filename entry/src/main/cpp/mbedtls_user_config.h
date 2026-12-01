#ifndef OPSPOCKET_MBEDTLS_USER_CONFIG_H
#define OPSPOCKET_MBEDTLS_USER_CONFIG_H

/* Enable pthread mutex protection for shared mbedtls entropy / ctr_drbg state across threads. */
#define MBEDTLS_THREADING_C
#define MBEDTLS_THREADING_PTHREAD

#endif /* OPSPOCKET_MBEDTLS_USER_CONFIG_H */
