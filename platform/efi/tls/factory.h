#include <mbedtls/sha256.h>

// Mbed TLS writes DER backwards. Keep both sector-sized buffers private to
// the adapter and retain the validated lengths across the TLS startup call.
static unsigned char certificate[512], private_key[512];
static unsigned char *cert_der, *key_der;
static size_t cert_len, key_len;

int rescue_load_credentials(const unsigned char *cert, const unsigned char *secret,
                            int cn, int kn, unsigned char *fingerprint) {
  if (cn <= 0 || cn > 512 || kn <= 0 || kn > 512)
    return -1;
  memcpy(certificate, cert, 512);
  memcpy(private_key, secret, 512);
  cert_len = cn;
  key_len = kn;
  cert_der = certificate + 512 - cn;
  key_der = private_key + 512 - kn;
  return mbedtls_sha256(cert_der, cert_len, fingerprint, 0);
}

int rescue_generate_credentials(unsigned char *cert, unsigned char *secret,
                                int *lengths) {
  int result = -1;
  unsigned char serial[16];
  mbedtls_x509write_cert writer;
  mbedtls_x509_san_list san = {0};
  san.node.type = MBEDTLS_X509_SAN_DNS_NAME;
  san.node.san.unstructured_name.p = (unsigned char *)"rescue.local";
  san.node.san.unstructured_name.len = sizeof("rescue.local") - 1;
  mbedtls_memory_buffer_alloc_init(arena, sizeof(arena));
  mbedtls_ctr_drbg_init(&random_source);
  mbedtls_pk_init(&key);
  mbedtls_x509write_crt_init(&writer);
  if (mbedtls_ctr_drbg_seed(&random_source, rescue_entropy, NULL, NULL, 0) ||
      mbedtls_ctr_drbg_random(&random_source, serial, sizeof(serial)) ||
      mbedtls_pk_setup(&key, mbedtls_pk_info_from_type(MBEDTLS_PK_ECKEY)) ||
      mbedtls_ecp_gen_key(MBEDTLS_ECP_DP_SECP256R1, mbedtls_pk_ec(key),
                          mbedtls_ctr_drbg_random, &random_source))
    goto done;
  serial[0] = (serial[0] & 0x7f) | 1;
  mbedtls_x509write_crt_set_md_alg(&writer, MBEDTLS_MD_SHA256);
  mbedtls_x509write_crt_set_subject_key(&writer, &key);
  mbedtls_x509write_crt_set_issuer_key(&writer, &key);
  if (mbedtls_x509write_crt_set_subject_name(&writer, "CN=rescue.local") ||
      mbedtls_x509write_crt_set_issuer_name(&writer, "CN=rescue.local") ||
      mbedtls_x509write_crt_set_serial_raw(&writer, serial, sizeof(serial)) ||
      mbedtls_x509write_crt_set_subject_alternative_name(&writer, &san) ||
      mbedtls_x509write_crt_set_basic_constraints(&writer, 0, -1) ||
      mbedtls_x509write_crt_set_validity(&writer, "20260101000000", "20491231235959"))
    goto done;
  lengths[0] = mbedtls_x509write_crt_der(&writer, cert, 512,
                                         mbedtls_ctr_drbg_random, &random_source);
  lengths[1] = mbedtls_pk_write_key_der(&key, secret, 512);
  if (lengths[0] > 0 && lengths[1] > 0)
    result = 0;
done:
  mbedtls_x509write_crt_free(&writer);
  mbedtls_pk_free(&key);
  mbedtls_ctr_drbg_free(&random_source);
  mbedtls_memory_buffer_alloc_free();
  return result;
}

// Freestanding dependency of the Mbed TLS validity writer.
char *strncpy(char *dest, const char *src, size_t n) {
  size_t i = 0;
  for (; i < n && src[i]; i++)
    dest[i] = src[i];
  for (; i < n; i++)
    dest[i] = 0;
  return dest;
}
