// Threshold-key prototype (synthetic data): 2-of-2 joint key generation.
// Party A (agency) makes the first key share; party B (hospital) extends it
// into the joint public key. Each secret share is written only to its own home.
//
// Usage: varalustro_keygen_threshold <home_A> <home_B> <public_home> [noise_estimate]
#include "common.hpp"

int main(int argc, char* argv[]) {
    if (argc < 4) { std::cerr << "usage: keygen_threshold <home_A> <home_B> <public_home>\n"; return 2; }
    const std::string a = argv[1], b = argv[2], pub = argv[3];
    for (auto& d : {a, b, pub}) std::filesystem::create_directories(d);

    CCParams<CryptoContextCKKSRNS> p;
    p.SetSecurityLevel(HEStd_128_classic);
    p.SetRingDim(vl::kRingDim);
    p.SetMultiplicativeDepth(vl::kDepth);  // Multiplicative depth 2.
    p.SetScalingModSize(vl::kScalingBits);
    p.SetFirstModSize(vl::kFirstModBits);
    p.SetScalingTechnique(FLEXIBLEAUTO);
    // CKKS noise flooding (OpenFHE NOISE_FLOODING_DECRYPT, phase 2 of 2): every
    // decryption, including each party's partial decryption, adds flooding
    // noise sized from the phase-1 noise estimate. (SetMultipartyMode is not
    // available for CKKS in this OpenFHE.) Statistical security and adversarial
    // queries stay at their defaults.
    if (argc > 4) {
        p.SetDecryptionNoiseMode(NOISE_FLOODING_DECRYPT);
        p.SetExecutionMode(EXEC_EVALUATION);
        p.SetNoiseEstimate(std::stod(argv[4]));
    }

    CryptoContext<DCRTPoly> cc = GenCryptoContext(p);
    cc->Enable(PKE);
    cc->Enable(KEYSWITCH);
    cc->Enable(LEVELEDSHE);
    cc->Enable(MULTIPARTY);

    auto kpA = cc->KeyGen();                               // party A share
    auto kpB = cc->MultipartyKeyGen(kpA.publicKey);        // party B share, joint public key
    // No evaluation keys: the circuit only multiplies by plaintexts.

    vl::save(pub + "/cc.bin", cc);
    vl::save(pub + "/pk.bin", kpB.publicKey);              // joint public key
    vl::save(a + "/sk_share.bin", kpA.secretKey);
    vl::save(b + "/sk_share.bin", kpB.secretKey);
    std::cout << "keygen_threshold: joint public key written; one secret share per party" << std::endl;
    return 0;
}
