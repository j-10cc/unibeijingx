// Host replay of the NewtonScript matcher against the packed HWR1 dictionaries.
#include <algorithm>
#include <array>
#include <chrono>
#include <cstdint>
#include <cstdlib>
#include <fstream>
#include <iostream>
#include <iterator>
#include <limits>
#include <stdexcept>
#include <vector>

using Byte = std::uint8_t;
using Bytes = std::vector<Byte>;
using Clock = std::chrono::steady_clock;
constexpr std::size_t TopK = 5;

unsigned readBigEndian(const Byte* data, std::size_t count) {
    unsigned value = 0;
    for (std::size_t i = 0; i < count; ++i) value = value * 256 + data[i];
    return value;
}

Bytes readFile(const char* path) {
    std::ifstream file(path, std::ios::binary);
    if (!file) throw std::runtime_error(path);
    return {std::istreambuf_iterator<char>(file), {}};
}

int angleDistance(int left, int right) {
    int delta = std::abs(left - right);
    return std::min(delta, 8 - delta);
}

struct Stroke {
    Byte directionLength;
    Byte position;
};

struct Ranked {
    int score = std::numeric_limits<int>::max();
    unsigned character = 0;
    unsigned reference = 0;
};

bool better(Ranked left, Ranked right) {
    return left.score < right.score || (left.score == right.score && left.character < right.character);
}

template<std::size_t Size>
void keep(std::array<Ranked, Size>& matches, Ranked candidate, std::size_t capacity = Size) {
    std::size_t index = capacity - 1;
    if (!better(candidate, matches[index])) return;
    while (index && better(candidate, matches[index - 1])) {
        matches[index] = matches[index - 1];
        --index;
    }
    matches[index] = candidate;
}

class Dictionary {
public:
    explicit Dictionary(const char* path) : data(readFile(path)) {
        if (data.size() < 16 || readBigEndian(data.data(), 4) != 0x48575231 || data[4] != 3) {
            throw std::runtime_error("Invalid HWR1 dictionary");
        }
        auto bucketCount = data[5] + 2u;
        if (data.size() < 8 + 4 * bucketCount || offset(0) != 8 + 4 * bucketCount ||
                offset(bucketCount - 1) != data.size()) {
            throw std::runtime_error("Invalid bucket offsets");
        }
        for (unsigned i = 0; i + 1 < bucketCount; ++i) {
            if (offset(i + 1) < offset(i) || (offset(i + 1) - offset(i)) % width(i) != 0) {
                throw std::runtime_error("Invalid HWR1 bucket");
            }
        }
    }

    template<std::size_t Size = TopK>
    std::array<Ranked, Size> recognize(const std::vector<Stroke>& query, bool bounded = false,
                                      std::size_t capacity = Size, int limit = std::numeric_limits<int>::max()) const {
        std::array<Ranked, Size> matches{};
        auto count = query.size();
        if (count == 0 || count > data[5]) return matches;
        for (auto start = offset(count), end = offset(count + 1); start < end; start += width(count)) {
            int value = score(query, start, limit);
            if (value <= limit) {
                keep(matches, {value, character(start), 0}, capacity);
                if (bounded && matches[capacity - 1].character) limit = matches[capacity - 1].score - 1;
            }
        }
        return matches;
    }

    unsigned character(unsigned offset) const { return readBigEndian(data.data() + offset, 2); }

    int pairScore(Stroke input, const Byte* record, unsigned count, unsigned i) const {
        int a = input.directionLength, b = record[2 + i];
        int lengthA = a / 64, lengthB = b / 64;
        int value = 2 * std::abs(lengthA - lengthB);
        if (lengthA > 0 && lengthB > 0) {
            value += angleDistance(a % 8, b % 8) + angleDistance((a / 8) % 8, (b / 8) % 8);
        }
        {
            int packed = record[2 + count + i / 2];
            int xy = (i % 2 == 0) ? packed % 16 : packed / 16;
            int position = input.position;
            value += std::abs(position % 4 - xy % 4) + std::abs(position / 4 - xy / 4);
        }
        return value;
    }

    int score(const std::vector<Stroke>& query, unsigned offset, int limit) const {
        const Byte* record = data.data() + offset;
        int value = 0;
        for (unsigned i = 0; i < query.size() && value <= limit; ++i) {
            value += pairScore(query[i], record, query.size(), i);
        }
        return value;
    }

    template<std::size_t Size = TopK>
    std::array<Ranked, Size> adjacentBounded(const std::vector<Stroke>& query, std::size_t capacity,
                                            int ceiling = 32767) const {
        std::array<Ranked, Size> matches{};
        int input = static_cast<int>(query.size());
        for (int count = std::max(1, input - 1); count <= std::min(input + 1, int(data[5])); ++count) {
            if (count == input) continue;
            int aligned = std::min(input, count);
            int queryShift = input > count;
            int templateShift = 1 - queryShift;
            auto cutoff = [&]() {
                auto last = matches[capacity - 1];
                int score = last.character ? last.score : ceiling;
                return ((score + 1) * aligned - 1) / 64 - 6;
            };
            int limit = cutoff();
            for (auto start = offset(count), stop = offset(count + 1); start < stop && limit >= 0; start += width(count)) {
                const Byte* record = data.data() + start;
                int plain = 0, skipped = 0;
                for (int i = 0; i < aligned && (plain <= limit || skipped <= limit); ++i) {
                    skipped = std::min(plain, skipped) + pairScore(query[i + queryShift], record, count, i + templateShift);
                    plain += pairScore(query[i], record, count, i);
                }
                int value = std::min(plain, skipped);
                if (value <= limit) {
                    keep(matches, {64 * (value + 6) / aligned, character(start), 0}, capacity);
                    limit = cutoff();
                }
            }
        }
        return matches;
    }

private:
    std::size_t offset(std::size_t bucket) const { return readBigEndian(data.data() + 8 + 4 * bucket, 4); }
    std::size_t width(std::size_t strokes) const { return 2 + strokes + (strokes + 1) / 2; }
    Bytes data;
};

std::array<Ranked, TopK> mergeCandidates(std::array<Ranked, TopK> baseline,
                                        std::array<Ranked, TopK> alternatives) {
    std::array<Ranked, TopK> matches{};
    std::size_t used = 0;
    auto append = [&](Ranked next) {
        if (next.character && used < TopK && std::none_of(matches.begin(), matches.begin() + used, [&](Ranked item) {
            return item.character == next.character;
        })) matches[used++] = next;
    };
    for (int i = 0; i < 3; ++i) append(baseline[i]);
    for (auto item : alternatives) append(item);
    for (int i = 3; i < 5; ++i) append(baseline[i]);
    return matches;
}

template<typename Search>
std::array<Ranked, TopK> recognizeFast(const Search& dictionary, const std::vector<Stroke>& query) {
    auto baseline = dictionary.recognize(query, true);
    auto reserved = std::count_if(baseline.begin(), baseline.begin() + 3,
                                  [](Ranked item) { return item.character != 0; });
    for (auto& item : baseline) {
        if (item.character) item.score = 64 * item.score / static_cast<int>(query.size());
    }
    return mergeCandidates(baseline, dictionary.adjacentBounded(query, TopK - reserved));
}

bool weakPrimary(const std::array<Ranked, TopK>& primary) {
    int best = std::numeric_limits<int>::max();
    int runner = best;
    for (auto item : primary) {
        runner = std::min(runner, std::max(best, item.score));
        best = std::min(best, item.score);
    }
    return best >= 176 && runner - best <= 32;
}

template<typename Search>
std::array<Ranked, TopK> supplementWeak(const Search& dictionary, const std::vector<Stroke>& query,
                                       std::array<Ranked, TopK> primary, int originalLimit) {
    int fifthLimit = std::min(192, primary[4].score - 33);
    int fourthLimit = std::min(192, primary[3].score - 33);
    int ceiling = std::max(fifthLimit, fourthLimit);
    int count = static_cast<int>(query.size());
    auto secondary = dictionary.recognize(query, true, 2, ((ceiling + 1) * count - 1) / 64);
    for (auto& item : secondary) {
        if (item.character) item.score = 64 * item.score / count;
    }
    if (secondary[1].character) ceiling = secondary[1].score;
    for (auto item : dictionary.adjacentBounded(query, 2, ceiling)) {
        if (item.character) keep(secondary, item, 2);
    }
    if (secondary[1].character && secondary[0].score <= originalLimit &&
            secondary[1].score <= fourthLimit) {
        primary[3] = secondary[0];
        primary[4] = secondary[1];
    } else if (secondary[0].character && secondary[0].score <= fifthLimit) {
        primary[4] = secondary[0];
    }
    return primary;
}

template<typename Search>
std::array<Ranked, TopK> recognizeTiered(const Search& first, const Search& second,
                                       const std::vector<Stroke>& query) {
    auto primary = recognizeFast(first, query);
    if (!primary.back().character) {
        auto fallback = recognizeFast(second, query);
        auto next = fallback.begin();
        for (auto& item : primary) {
            if (!item.character) item = *next++;
        }
        return primary;
    }
    if (primary.back().score == 0) return primary;
    int ceiling = std::max(0, std::min(192, primary.back().score - 65));
    if (weakPrimary(primary)) return supplementWeak(second, query, primary, ceiling);
    int count = static_cast<int>(query.size());
    auto exact = second.recognize(query, true, 1, ((ceiling + 1) * count - 1) / 64)[0];
    if (exact.character) {
        exact.score = 64 * exact.score / count;
        if (exact.score == 0) {
            primary.back() = exact;
            return primary;
        }
        ceiling = exact.score;
    }
    auto adjacent = second.adjacentBounded(query, 1, ceiling)[0];
    auto best = better(adjacent, exact) ? adjacent : exact;
    if (best.character) primary.back() = best;
    return primary;
}

constexpr std::size_t ExpandedCount = 10;
using ExpandedRanks = std::array<Ranked, ExpandedCount>;

struct BucketRanks {
    ExpandedRanks exact;
    ExpandedRanks adjacent;

    std::array<Ranked, TopK> recognize(const std::vector<Stroke>&, bool,
                                      std::size_t capacity = TopK, int limit = 32767) const {
        return prefix(exact, capacity, limit);
    }

    std::array<Ranked, TopK> adjacentBounded(const std::vector<Stroke>&, std::size_t capacity,
                                           int ceiling = 32767) const {
        return prefix(adjacent, capacity, ceiling);
    }

private:
    static std::array<Ranked, TopK> prefix(const ExpandedRanks& ranks, std::size_t capacity, int limit) {
        std::array<Ranked, TopK> result{};
        for (std::size_t i = 0; i < capacity && ranks[i].character && ranks[i].score <= limit; ++i) {
            result[i] = ranks[i];
        }
        return result;
    }
};

BucketRanks searchBuckets(const Dictionary& dictionary, const std::vector<Stroke>& query, int ceiling) {
    int count = static_cast<int>(query.size());
    return {
        dictionary.recognize<ExpandedCount>(query, true, ExpandedCount, ((ceiling + 1) * count - 1) / 64),
        dictionary.adjacentBounded<ExpandedCount>(query, ExpandedCount, ceiling),
    };
}

void addRanks(ExpandedRanks& best, const BucketRanks& ranks, int count) {
    for (auto item : ranks.exact) {
        if (item.character) {
            item.score = 64 * item.score / count;
            keep(best, item);
        }
    }
    for (auto item : ranks.adjacent) {
        if (item.character) keep(best, item);
    }
}

ExpandedRanks appendDistinct(const std::array<Ranked, TopK>& prefix, const ExpandedRanks& best) {
    ExpandedRanks out{};
    auto end = std::copy_if(prefix.begin(), prefix.end(), out.begin(), [](Ranked item) { return item.character != 0; });
    for (auto item : best) {
        if (!item.character || end == out.end()) break;
        if (std::none_of(out.begin(), end, [&](Ranked existing) { return existing.character == item.character; })) {
            *end++ = item;
        }
    }
    return out;
}

ExpandedRanks recognizeTen(const Dictionary& first, const Dictionary& second, const std::vector<Stroke>& query) {
    int count = static_cast<int>(query.size());
    auto primary = searchBuckets(first, query, 32767);
    ExpandedRanks best{};
    addRanks(best, primary, count);
    int ceiling = best.back().character ? std::max(192, best.back().score) : 32767;
    auto secondary = searchBuckets(second, query, ceiling);
    addRanks(best, secondary, count);
    return appendDistinct(recognizeTiered(primary, secondary, query), best);
}

std::vector<Stroke> readStrokes(const Bytes& input, std::size_t& offset) {
    if (offset == input.size()) throw std::runtime_error("Missing query");
    unsigned count = input[offset++];
    if (offset + 2 * count > input.size()) throw std::runtime_error("Invalid query");
    std::vector<Stroke> query;
    query.reserve(count);
    for (unsigned i = 0; i < count; ++i, offset += 2) {
        query.push_back({input[offset], input[offset + 1]});
    }
    return query;
}

int main(int argc, char** argv) {
    try {
        if (argc != 5) {
            throw std::runtime_error("Usage: matcher full-C.bin level1-C.bin level2-C.bin queries.bin");
        }
        Dictionary c(argv[1]), first(argv[2]), second(argv[3]);
        Bytes input = readFile(argv[4]);
        for (std::size_t i = 0, trial = 0; i < input.size(); ++trial) {
            auto query = readStrokes(input, i);
            if (query.empty()) throw std::runtime_error("Invalid query");
            std::array<Ranked, TopK> original{};
            ExpandedRanks extended{};
            long long nanoseconds[2];
            for (int run = 0; run < 2; ++run) {
                int mode = (trial + run) % 2;
                auto start = Clock::now();
                if (mode == 0) original = recognizeTiered(first, second, query);
                else extended = recognizeTen(first, second, query);
                nanoseconds[mode] = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - start).count();
            }
            // Independently check the shared scans against a search of the unsplit C dictionary.
            ExpandedRanks fullRanks{};
            addRanks(fullRanks, searchBuckets(c, query, 32767), static_cast<int>(query.size()));
            auto expected = appendDistinct(original, fullRanks);
            if (!std::equal(extended.begin(), extended.end(), expected.begin(), [](Ranked a, Ranked b) {
                return a.character == b.character;
            })) throw std::runtime_error("Ten-candidate rank mismatch at sample " + std::to_string(trial));
            for (auto item : original) std::cout << item.character << ' ';
            for (std::size_t i = TopK; i < ExpandedCount; ++i) std::cout << "0 ";
            std::cout << nanoseconds[0] << ' ';
            for (auto item : extended) std::cout << item.character << ' ';
            std::cout << nanoseconds[1] << '\n';
        }
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
