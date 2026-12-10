// Varalustro encrypt (client side): packs the synthetic daily query counts,
// one ciphertext per lag day, one slot per (state, day), and encrypts them.
// Slots under the minimum group size arrive already zeroed by the design step;
// this program also refuses any count outside [0, kMaxCount].
//
// Usage: varalustro_encrypt <client_home> <client_counts_synthetic.csv>
#include "common.hpp"

int main(int argc, char* argv[]) {
    if (argc < 3) { std::cerr << "usage: varalustro_encrypt <client_home> <counts.csv>\n"; return 2; }
    const std::string home = argv[1];
    auto cols = vl::read_csv_columns(argv[2], vl::kLags);
    const size_t n = cols[0].size();

    CryptoContext<DCRTPoly> cc;
    PublicKey<DCRTPoly> pk;
    vl::load(home + "/cc.bin", cc);
    vl::load(home + "/pk.bin", pk);
    if (n > cc->GetRingDimension() / 2) throw std::runtime_error("more slots than fit in one ciphertext");

    for (int k = 0; k < vl::kLags; ++k) {
        for (size_t i = 0; i < n; ++i)
            if (cols[k][i] < 0 || cols[k][i] > vl::kMaxCount)
                throw std::runtime_error("count out of bounds at row " + std::to_string(i));
        // Encode at level 1: the circuit needs one level, so the top tower is dead weight.
        auto pt = cc->MakeCKKSPackedPlaintext(cols[k], 1, vl::kStartLevel);
        vl::save(home + "/" + vl::ct_name(k), cc->Encrypt(pk, pt));
    }
    std::cout << "encrypt: " << vl::kLags << " ciphertexts, " << n << " slots each" << std::endl;
    return 0;
}
