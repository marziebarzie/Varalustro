// Threshold-key prototype (synthetic data): fused 2-of-2 decryption, plus a
// check that either party alone gets nothing usable.
//
// Usage: varalustro_decrypt_threshold <public_home> <home_A> <home_B> <n_slots> <out.csv> <twin.csv>
#include "common.hpp"

#include <cmath>
#include <iomanip>

static double max_err(const std::vector<double>& v, const std::vector<double>& twin, size_t n) {
    double m = 0;
    for (size_t i = 0; i < n; ++i) m = std::max(m, std::abs(v[i] - twin[i]));
    return m;
}

int main(int argc, char* argv[]) {
    if (argc < 7) { std::cerr << "usage: decrypt_threshold <pub> <A> <B> <n> <out.csv> <twin.csv>\n"; return 2; }
    const std::string pub = argv[1], a = argv[2], b = argv[3];
    const size_t n = std::stoul(argv[4]);

    CryptoContext<DCRTPoly> cc;
    PrivateKey<DCRTPoly> skA, skB;
    Ciphertext<DCRTPoly> ct;
    vl::load(pub + "/cc.bin", cc);
    vl::load(pub + "/ct_result.bin", ct);
    vl::load(a + "/sk_share.bin", skA);
    vl::load(b + "/sk_share.bin", skB);
    auto twin = vl::read_csv_columns(argv[6], 2)[1];

    // Each party makes a partial decryption with its own share; only the fusion reads.
    auto partA = cc->MultipartyDecryptLead({ct}, skA);
    auto partB = cc->MultipartyDecryptMain({ct}, skB);
    Plaintext fused;
    cc->MultipartyDecryptFusion({partA[0], partB[0]}, &fused);
    fused->SetLength(n);
    auto v = fused->GetRealPackedValue();
    std::ofstream out(argv[5]);
    out << "slot,estimate\n" << std::setprecision(12);
    for (size_t i = 0; i < n; ++i) out << i << "," << v[i] << "\n";
    std::cout << "fused 2-of-2 decryption: " << n << " estimates written" << std::endl;

    // One party alone: decrypting with a single share must not recover the values.
    for (auto& [name, sk] : {std::pair<std::string, PrivateKey<DCRTPoly>>{"A alone", skA}, {"B alone", skB}}) {
        try {
            Plaintext pt;
            cc->Decrypt(sk, ct, &pt);
            pt->SetLength(n);
            double e = max_err(pt->GetRealPackedValue(), twin, n);
            std::cout << "single party (" << name << "): decoded, max error vs twin " << e
                      << (e > 1.0 ? "  -> FAILS to recover the values" : "  -> RECOVERED (bad)") << std::endl;
        } catch (const std::exception& ex) {
            std::cout << "single party (" << name << "): decryption refused (" << std::string(ex.what()).substr(0, 80)
                      << ")  -> FAILS to recover the values" << std::endl;
        }
    }
    return 0;
}
