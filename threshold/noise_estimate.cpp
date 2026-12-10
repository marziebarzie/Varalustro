// Threshold prototype, noise flooding phase 1 of 2: run the same circuit once
// in OpenFHE's EXEC_NOISE_ESTIMATION mode with a throwaway single key, and
// print the measured noise (log2) for phase 2. Keys from this run are discarded.
//
// Usage: varalustro_noise_estimate <counts.csv> <server_model.csv>
#include "common.hpp"

int main(int argc, char* argv[]) {
    if (argc < 3) { std::cerr << "usage: noise_estimate <counts.csv> <server_model.csv>\n"; return 2; }
    CCParams<CryptoContextCKKSRNS> p;
    p.SetSecurityLevel(HEStd_128_classic);
    p.SetRingDim(vl::kRingDim);
    p.SetMultiplicativeDepth(vl::kDepth);  // Multiplicative depth 2.
    p.SetScalingModSize(vl::kScalingBits);
    p.SetFirstModSize(vl::kFirstModBits);
    p.SetScalingTechnique(FLEXIBLEAUTO);
    p.SetDecryptionNoiseMode(NOISE_FLOODING_DECRYPT);
    p.SetExecutionMode(EXEC_NOISE_ESTIMATION);
    CryptoContext<DCRTPoly> cc = GenCryptoContext(p);
    cc->Enable(PKE);
    cc->Enable(KEYSWITCH);
    cc->Enable(LEVELEDSHE);
    auto kp = cc->KeyGen();

    auto counts = vl::read_csv_columns(argv[1], vl::kLags);
    auto model = vl::read_csv_columns(argv[2], 1 + vl::kLags);
    std::vector<Ciphertext<DCRTPoly>> cts(vl::kLags);
    std::vector<Plaintext> w(vl::kLags);
    for (int k = 0; k < vl::kLags; ++k) {
        cts[k] = cc->Encrypt(kp.publicKey, cc->MakeCKKSPackedPlaintext(counts[k], 1, vl::kStartLevel));
        w[k] = cc->MakeCKKSPackedPlaintext(model[1 + k], 1, vl::kStartLevel);
    }
    Plaintext off = cc->MakeCKKSPackedPlaintext(model[0], 1, vl::kStartLevel);
    auto out = vl::run_circuit(cc, cts, w, off);
    Plaintext noise;
    cc->Decrypt(kp.secretKey, out, &noise);
    std::cout << noise->GetLogError() << std::endl;
    return 0;
}
