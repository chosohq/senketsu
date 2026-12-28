#include <limits.h>
#include <string.h>
#include <openssl/err.h>
#include <openssl/ssl.h>
#include <openssl/x509v3.h>

static int no_password(char *buf, int size, int writing, void *arg) {
    (void)buf;
    (void)size;
    (void)writing;
    (void)arg;
    return -1;
}

SSL_CTX *senketsu_tls_context(const unsigned char *pem, size_t n) {
    if (!pem || !n || n > INT_MAX || memchr(pem, 0, n)) return NULL;
    ERR_clear_error();
    SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());
    BIO *roots = BIO_new_mem_buf(pem, (int)n);
    int loaded = 0;
    if (!ctx || !roots || !SSL_CTX_set_min_proto_version(ctx, TLS1_3_VERSION)) goto fail;
    SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER, NULL);
    SSL_CTX_set_options(ctx, SSL_OP_NO_RENEGOTIATION);
    for (;;) {
        X509 *cert = PEM_read_bio_X509_AUX(roots, NULL, no_password, NULL);
        if (!cert) {
            unsigned long err = ERR_peek_last_error();
            if (!loaded || !BIO_eof(roots) || ERR_GET_LIB(err) != ERR_LIB_PEM ||
                ERR_GET_REASON(err) != PEM_R_NO_START_LINE) goto fail;
            break;
        }
        int ok = X509_STORE_add_cert(SSL_CTX_get_cert_store(ctx), cert);
        X509_free(cert);
        if (!ok) goto fail;
        loaded = 1;
    }
    ERR_clear_error();
    BIO_free(roots);
    return ctx;
fail:
    BIO_free(roots);
    SSL_CTX_free(ctx);
    ERR_clear_error();
    return NULL;
}

void senketsu_tls_release(SSL_CTX *ctx) { SSL_CTX_free(ctx); }

SSL *senketsu_tls_client(SSL_CTX *ctx, const unsigned char *host, size_t n, int ip) {
    static const unsigned char protocols[] = "\x08http/1.1";
    char name[256];
    if (!ctx || !host || !n || n >= sizeof name || memchr(host, 0, n)) return NULL;
    memcpy(name, host, n);
    name[n] = 0;
    ERR_clear_error();
    SSL *ssl = SSL_new(ctx);
    BIO *in = BIO_new(BIO_s_mem()), *out = BIO_new(BIO_s_mem());
    if (!ssl || !in || !out || SSL_set_alpn_protos(ssl, protocols, sizeof protocols - 1)) goto fail;
    if (ip) {
        if (!X509_VERIFY_PARAM_set1_ip_asc(SSL_get0_param(ssl), name)) goto fail;
    } else {
        SSL_set_hostflags(ssl, X509_CHECK_FLAG_NO_PARTIAL_WILDCARDS | X509_CHECK_FLAG_NEVER_CHECK_SUBJECT);
        if (!SSL_set1_host(ssl, name) || !SSL_set_tlsext_host_name(ssl, name)) goto fail;
    }
    SSL_set_bio(ssl, in, out);
    SSL_set_connect_state(ssl);
    return ssl;
fail:
    BIO_free(in);
    BIO_free(out);
    SSL_free(ssl);
    ERR_clear_error();
    return NULL;
}

void senketsu_tls_free(SSL *ssl) { SSL_free(ssl); }

static int step(SSL *ssl, int ret) {
    switch (SSL_get_error(ssl, ret)) {
        case SSL_ERROR_WANT_READ: return -2;
        case SSL_ERROR_ZERO_RETURN: return 0;
        default: return -1;
    }
}

int senketsu_tls_handshake(SSL *ssl) {
    ERR_clear_error();
    int ret = SSL_do_handshake(ssl);
    if (ret != 1) return step(ssl, ret);
    const unsigned char *alpn;
    unsigned int n = 0;
    SSL_get0_alpn_selected(ssl, &alpn, &n);
    if (n && (n != 8 || memcmp(alpn, "http/1.1", 8))) return -1;
    return SSL_get0_peer_certificate(ssl) && SSL_get_verify_result(ssl) == X509_V_OK ? 1 : -1;
}

int senketsu_tls_read(SSL *ssl, unsigned char *dst, size_t n) {
    if (!dst || !n || n > INT_MAX) return -1;
    ERR_clear_error();
    int ret = SSL_read(ssl, dst, (int)n);
    return ret > 0 ? ret : step(ssl, ret);
}

int senketsu_tls_write(SSL *ssl, const unsigned char *src, size_t n) {
    if (!src || !n || n > INT_MAX) return -1;
    ERR_clear_error();
    int ret = SSL_write(ssl, src, (int)n);
    return ret > 0 ? ret : step(ssl, ret);
}

void senketsu_tls_shutdown(SSL *ssl) {
    ERR_clear_error();
    SSL_shutdown(ssl);
}

int senketsu_tls_ingest(SSL *ssl, const unsigned char *src, size_t n) {
    return src && n && n <= INT_MAX && BIO_write(SSL_get_rbio(ssl), src, (int)n) == (int)n;
}

int senketsu_tls_drain(SSL *ssl, unsigned char *dst, size_t n) {
    BIO *out = SSL_get_wbio(ssl);
    if (!BIO_ctrl_pending(out)) return 0;
    return dst && n && n <= INT_MAX ? BIO_read(out, dst, (int)n) : -1;
}

int senketsu_tls_pending(SSL *ssl) {
    return SSL_has_pending(ssl) || BIO_ctrl_pending(SSL_get_rbio(ssl)) || SSL_get_shutdown(ssl);
}
