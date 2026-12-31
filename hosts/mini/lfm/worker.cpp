#include "lfm.h"
#include <iostream>
#include <vector>

// One persistent engine. Each request is a header followed by prompt token IDs.
int main(int argc, char **argv) {
    if (argc != 3) return 1;
    constexpr int context = 32768;
    constexpr int nodes = 15;
    char error[1024] = {};
    auto engine = lfm_open(argv[1], argv[2], context + 64, context, nodes, error, sizeof error);
    if (!engine) {
        std::cerr << error << std::endl;
        return 1;
    }
    int count, eos, length, top_k;
    float temperature;
    unsigned seed;
    bool warmup = true;
    while (std::cin >> count >> eos >> length >> temperature >> top_k >> seed) {
        if (length < 1 || length >= context || count < 1 || count > context - length) return 2;
        std::vector<int> input(length);
        for (auto &token : input) {
            if (!(std::cin >> token)) return 2;
        }
        lfm_stats stats{};
        auto emit = [](int token, void *) { std::cout << token << '\n'; };
        if (lfm_generate(engine, input.data(), length, nullptr, 0, count, eos, nodes,
                         temperature, top_k, seed, 1, warmup, emit, nullptr, &stats, error, sizeof error)) {
            std::cerr << error << std::endl;
            return 2;
        }
        warmup = false;
        std::cout << "done " << stats.prefill_ms << " " << stats.decode_ms << std::endl;
    }
    lfm_close(engine);
}
