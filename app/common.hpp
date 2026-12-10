// Varalustro: shared parameters, file helpers and the encrypted circuit.
//
// The circuit is a same-day nowcast for every (state, day) slot at once:
//
//   estimate = offset[slot] + sum over lag k = 0..6 of  w_k[slot] * count_k[slot]
//
// count_k is the encrypted synthetic query count k days back, one ciphertext
// per lag, one slot per (state, day). w_k[slot] is the server's plaintext model
// weight already divided by that state's panel size, so the multiply turns a
// raw count into a rate and weights it in one step. offset[slot] is the
// intercept plus the anchor term on last Friday's public CDC value. That is one
// ciphertext-by-plaintext multiply per lag and some additions: one
// multiplicative level, inside a context built with depth 2.
#pragma once

#include "openfhe.h"

#include "ciphertext-ser.h"
#include "cryptocontext-ser.h"
#include "key/key-ser.h"
#include "scheme/ckksrns/ckksrns-ser.h"

#include <filesystem>
#include <fstream>
#include <sstream>
#include <stdexcept>
#include <string>
#include <vector>

using namespace lbcrypto;

namespace vl {

constexpr int kLags = 7;
constexpr uint32_t kRingDim = 65536;   // ring dimension used here
constexpr uint32_t kDepth = 2;         // Multiplicative depth 2.
constexpr uint32_t kScalingBits = 50;
constexpr uint32_t kFirstModBits = 60;
// Inputs start one level down: the circuit uses one of the two levels, so
// starting at level 1 drops a tower from every ciphertext and plaintext.
constexpr uint32_t kStartLevel = 1;
constexpr double kMaxCount = 20000.0;  // input bound enforced before encryption

// Reads a numeric CSV with one header row. Returns columns.
inline std::vector<std::vector<double>> read_csv_columns(const std::string& path, size_t ncols) {
    std::ifstream in(path);
    if (!in.is_open()) throw std::runtime_error("Cannot open " + path);
    std::string line;
    std::getline(in, line);  // header
    std::vector<std::vector<double>> cols(ncols);
    while (std::getline(in, line)) {
        if (line.empty() || line == "\r") continue;
        std::stringstream ss(line);
        std::string cell;
        for (size_t c = 0; c < ncols; ++c) {
            if (!std::getline(ss, cell, ',')) throw std::runtime_error("Short row in " + path);
            cols[c].push_back(std::stod(cell));
        }
    }
    return cols;
}

template <typename T>
inline void save(const std::string& path, const T& obj) {
    if (!Serial::SerializeToFile(path, obj, SerType::BINARY))
        throw std::runtime_error("Failed to write " + path);
}

template <typename T>
inline void load(const std::string& path, T& obj) {
    if (!Serial::DeserializeFromFile(path, obj, SerType::BINARY))
        throw std::runtime_error("Failed to read " + path);
}

inline std::string ct_name(int k) { return "ct_lag" + std::to_string(k) + ".bin"; }

// The one copy of the circuit. Every run mode (CPU, simulator, Fog) calls this.
inline Ciphertext<DCRTPoly> run_circuit(CryptoContext<DCRTPoly>& cc,
                                        std::vector<Ciphertext<DCRTPoly>>& counts,
                                        std::vector<Plaintext>& weights,
                                        Plaintext& offset) {
    Ciphertext<DCRTPoly> acc = cc->EvalMult(counts[0], weights[0]);
    for (int k = 1; k < kLags; ++k)
        acc = cc->EvalAdd(acc, cc->EvalMult(counts[k], weights[k]));
    acc = cc->EvalAdd(acc, offset);
    // Shrink to one tower: decrypt needs only that, and it is what travels back.
    return cc->Compress(acc, 1);
}

}  // namespace vl
