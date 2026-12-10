// Varalustro keygen (client side): builds the CKKS context and the key pair.
// The secret key is written only into the client home.
//
// Usage: varalustro_keygen <client_home>
#include "common.hpp"

int main(int argc, char* argv[]) {
    if (argc < 2) { std::cerr << "usage: varalustro_keygen <client_home>\n"; return 2; }
    const std::string home = argv[1];
    std::filesystem::create_directories(home);

    CCParams<CryptoContextCKKSRNS> p;
    p.SetSecurityLevel(HEStd_128_classic);
    p.SetRingDim(vl::kRingDim);
    p.SetMultiplicativeDepth(vl::kDepth);
    p.SetScalingModSize(vl::kScalingBits);
    p.SetFirstModSize(vl::kFirstModBits);
    p.SetScalingTechnique(FLEXIBLEAUTO);

    CryptoContext<DCRTPoly> cc = GenCryptoContext(p);
    cc->Enable(PKE);
    cc->Enable(KEYSWITCH);
    cc->Enable(LEVELEDSHE);

    auto kp = cc->KeyGen();
    // The circuit multiplies ciphertexts only by plaintexts and uses no
    // rotations, so it needs no relinearization or rotation keys.

    vl::save(home + "/cc.bin", cc);
    vl::save(home + "/pk.bin", kp.publicKey);
    vl::save(home + "/sk.bin", kp.secretKey);

    std::cout << "keygen: ring " << cc->GetRingDimension() << ", depth " << vl::kDepth
              << ", slots " << cc->GetRingDimension() / 2 << ", keys in " << home << std::endl;
    return 0;
}
