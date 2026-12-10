// Varalustro decrypt (client side): decrypts the result and writes one
// estimate per slot. Suppressed slots are dropped later using the layout.
//
// Usage: varalustro_decrypt <client_home> <n_slots> <out.csv>
#include "common.hpp"

#include <iomanip>

int main(int argc, char* argv[]) {
    if (argc < 4) { std::cerr << "usage: varalustro_decrypt <client_home> <n_slots> <out.csv>\n"; return 2; }
    const std::string home = argv[1];
    const size_t n = std::stoul(argv[2]);

    CryptoContext<DCRTPoly> cc;
    PrivateKey<DCRTPoly> sk;
    Ciphertext<DCRTPoly> ct;
    vl::load(home + "/cc.bin", cc);
    vl::load(home + "/sk.bin", sk);
    vl::load(home + "/ct_result.bin", ct);

    Plaintext pt;
    cc->Decrypt(sk, ct, &pt);
    pt->SetLength(n);
    auto v = pt->GetRealPackedValue();

    std::ofstream out(argv[3]);
    out << "slot,estimate\n" << std::setprecision(12);
    for (size_t i = 0; i < n; ++i) out << i << "," << v[i] << "\n";
    std::cout << "decrypt: " << n << " estimates written to " << argv[3] << std::endl;
    return 0;
}
