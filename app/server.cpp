// Varalustro server: computes the daily estimates on encrypted counts.
// It holds the model (plaintext weights and per-slot offsets) and never the
// secret key; it refuses to start if one is present in its home.
//
// Usage: varalustro_server <server_home> [--cpu] [--hollow]
//   --cpu     plain OpenFHE on this machine, no trace
//   default   records the computation as a trace and replays it: through the
//             local simulator, or on the Fog when launched under `fog submit`
#include "common.hpp"

#include "niobium/compiler.h"

int main(int argc, char* argv[]) {
    bool cpu = false;
    std::string home;
    std::vector<char*> rest = {argv[0]};
    for (int i = 1; i < argc; ++i) {
        std::string a = argv[i];
        if (a == "--cpu") cpu = true;
        else if (a.rfind("--", 0) != 0 && home.empty()) home = a;
        else rest.push_back(argv[i]);  // --hollow and other recorder flags
    }
    if (home.empty()) { std::cerr << "usage: varalustro_server <server_home> [--cpu]\n"; return 2; }
    if (std::filesystem::exists(home + "/sk.bin")) {
        std::cerr << "[REFUSED] a secret key is present in the server home" << std::endl;
        return 3;
    }

    CryptoContext<DCRTPoly> cc;
    vl::load(home + "/cc.bin", cc);
    std::vector<Ciphertext<DCRTPoly>> counts(vl::kLags);
    for (int k = 0; k < vl::kLags; ++k) vl::load(home + "/" + vl::ct_name(k), counts[k]);
    std::cout << "server: received " << vl::kLags << " ciphertexts" << std::endl;

    // Model: per-slot offset (intercept + anchor term) and per-slot lag weights.
    auto cols = vl::read_csv_columns(home + "/server_model.csv", 1 + vl::kLags);
    std::vector<Plaintext> weights(vl::kLags);
    for (int k = 0; k < vl::kLags; ++k) weights[k] = cc->MakeCKKSPackedPlaintext(cols[1 + k], 1, vl::kStartLevel);
    Plaintext offset = cc->MakeCKKSPackedPlaintext(cols[0], 1, vl::kStartLevel);

    Ciphertext<DCRTPoly> result;
    if (cpu) {
        result = vl::run_circuit(cc, counts, weights, offset);
    } else {
        int rargc = static_cast<int>(rest.size());
        niobium::compiler().init(rargc, rest.data());
        niobium::compiler().set_program_info("varalustro_server", "1.0", "Varalustro daily estimate");
        niobium::compiler().set_build_info(__FILE__, __LINE__, __TIMESTAMP__);
        niobium::Compiler::CacheParameters params;
        params.push_back({"workload", "varalustro"});
        niobium::compiler().cache_parameters(params);

        niobium::compiler().capture_crypto_context(cc);
        for (int k = 0; k < vl::kLags; ++k) {
            niobium::compiler().tag_input("count_lag" + std::to_string(k), counts[k]);
            niobium::compiler().tag_input("weight_lag" + std::to_string(k), weights[k]);
        }
        niobium::compiler().tag_input("offset", offset);
        niobium::compiler().tag_keys(cc);

        if (!niobium::compiler().is_cache_valid()) {
            const bool hollow = niobium::compiler().is_hollow_mode();
            niobium::compiler().enable_hollow_mode(hollow);
            niobium::compiler().start();
            auto out = vl::run_circuit(cc, counts, weights, offset);
            niobium::compiler().probe("estimate", out);
            niobium::compiler().stop();
            niobium::compiler().enable_hollow_mode(false);
        }
        if (!niobium::compiler().replay()) { std::cerr << "[ERROR] replay failed" << std::endl; return 1; }
        if (!niobium::compiler().result(cc, "estimate", result)) {
            std::cerr << "[ERROR] no result from replay" << std::endl;
            return 1;
        }
    }
    vl::save(home + "/ct_result.bin", result);
    std::cout << "server: returned the result, still encrypted" << std::endl;
    return 0;
}
