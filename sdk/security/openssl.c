#include <openssl/crypto.h>
#include <openssl/evp.h>
#include <openssl/sha.h>

EVP_MD_CTX *senketsu_sha256_new(void) {
    EVP_MD_CTX *ctx = EVP_MD_CTX_new();
    if (ctx && EVP_DigestInit_ex2(ctx, EVP_sha256(), NULL) != 1) {
        EVP_MD_CTX_free(ctx);
        return NULL;
    }
    return ctx;
}

int senketsu_sha256_update(EVP_MD_CTX *ctx, const unsigned char *data, size_t size) {
    return ctx && (size == 0 || (data && EVP_DigestUpdate(ctx, data, size) == 1));
}

int senketsu_sha256_finish(EVP_MD_CTX *ctx, unsigned char *out, size_t size) {
    unsigned int len = 0;
    return ctx && out && size == SHA256_DIGEST_LENGTH && EVP_MD_CTX_get_size(ctx) == SHA256_DIGEST_LENGTH &&
           EVP_DigestFinal_ex(ctx, out, &len) == 1 && len == SHA256_DIGEST_LENGTH;
}

void senketsu_sha256_free(EVP_MD_CTX *ctx) {
    EVP_MD_CTX_free(ctx);
}

int senketsu_secure_equal(const unsigned char *a, size_t n, const unsigned char *b, size_t m) {
    if ((!a && n) || (!b && m)) return 0;
    unsigned char expected[EVP_MAX_MD_SIZE], candidate[EVP_MAX_MD_SIZE];
    unsigned int left = 0, right = 0;
    const EVP_MD *sha256 = EVP_sha256();
    int equal = sha256 && EVP_Digest(a, n, expected, &left, sha256, NULL) == 1 &&
                EVP_Digest(b, m, candidate, &right, sha256, NULL) == 1 &&
                left == SHA256_DIGEST_LENGTH && right == SHA256_DIGEST_LENGTH &&
                CRYPTO_memcmp(expected, candidate, SHA256_DIGEST_LENGTH) == 0;
    OPENSSL_cleanse(expected, sizeof expected);
    OPENSSL_cleanse(candidate, sizeof candidate);
    return equal;
}
