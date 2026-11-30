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
    Dictionary(const char* path, Byte scheme) : data(readFile(path)), hasPositions(scheme == 3) {
        if (data.size() < 16 || readBigEndian(data.data(), 4) != 0x48575231 || data[4] != scheme) {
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

    unsigned character(unsigned bucket, unsigned index) const {
        return character(offset(bucket) + index * width(bucket));
    }

    unsigned character(unsigned offset) const { return readBigEndian(data.data() + offset, 2); }

    int pairScore(Stroke input, const Byte* record, unsigned count, unsigned i) const {
        int a = input.directionLength, b = record[2 + i];
        int lengthA = a / 64, lengthB = b / 64;
        int value = 2 * std::abs(lengthA - lengthB);
        if (lengthA > 0 && lengthB > 0) {
            value += angleDistance(a % 8, b % 8) + angleDistance((a / 8) % 8, (b / 8) % 8);
        }
        if (hasPositions) {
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

    // Compare pen-order sequences with one omitted template or input stroke.
    std::array<Ranked, TopK> alternative(const std::vector<Stroke>& query, bool exact, bool adjacent) const {
        std::array<Ranked, TopK> matches{};
        int input = static_cast<int>(query.size());
        if (!input) return matches;
        for (int count = std::max(1, input - 1); count <= std::min(input + 1, int(data[5])); ++count) {
            if ((count == input && !exact) || (count != input && !adjacent)) continue;
            int aligned = std::min(input, count);
            for (auto start = offset(count), stop = offset(count + 1); start < stop; start += width(count)) {
                const Byte* record = data.data() + start;
                // Rank by mean cost per stroke, with a fixed penalty for changing the count.
                int limit = matches.back().score == std::numeric_limits<int>::max()
                    ? 32767 : ((matches.back().score + 1) * aligned - 1) / 64;
                int plain = 0, skipped = 0;
                for (int i = 0; i < aligned; ++i) {
                    if (count != input) {
                        auto q = i + (input > count ? 1 : 0);
                        auto t = i + (count > input ? 1 : 0);
                        skipped = std::min(skipped, plain) + pairScore(query[q], record, count, t);
                    }
                    plain += pairScore(query[i], record, count, i);
                    if (count == input ? plain > limit : std::min(plain, skipped) + 6 > limit) break;
                }
                int value = count == input ? plain : std::min(plain, skipped) + 6;
                if (value <= limit) {
                    keep(matches, {64 * value / aligned, character(start), 0});
                }
            }
        }
        return matches;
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
    std::size_t width(std::size_t strokes) const { return 2 + strokes + (hasPositions ? (strokes + 1) / 2 : 0); }
    Bytes data;
    bool hasPositions;
};

using Shape = std::uint64_t;

Shape readShape(const Byte* input) {
    return (Shape(readBigEndian(input, 4)) << 32) | readBigEndian(input + 4, 4);
}

Shape dilate(Shape ink) {
    return ink | ((ink & 0xfefefefefefefefeULL) >> 1) | ((ink & 0x7f7f7f7f7f7f7f7fULL) << 1)
        | (ink >> 8) | (ink << 8);
}

int shapeDistance(Shape query, Shape queryDilated, Shape target) {
    return 2 * __builtin_popcountll(query ^ target) + 3 * __builtin_popcountll(target & ~queryDilated);
}

class ShapeIndex {
public:
    explicit ShapeIndex(const char* path) : data(readFile(path)) {
        if (data.size() < 8 || readBigEndian(data.data(), 4) != 0x48575333) {
            throw std::runtime_error("Invalid HWS3 index");
        }
    }

    std::array<Ranked, TopK> recognize(Shape shape, const std::vector<Stroke>& strokes, const Dictionary& c) const {
        std::array<Ranked, 12> groups{};
        unsigned groupCount = readBigEndian(data.data() + 4, 2);
        unsigned firstGroup = 8 + 2 * (data[6] + 2);
        unsigned records = firstGroup + 12 * groupCount;
        auto tolerant = dilate(shape);
        for (unsigned i = 0; i < groupCount; ++i) {
            unsigned offset = firstGroup + 12 * i;
            keep(groups, {shapeDistance(shape, tolerant, readShape(data.data() + offset)), i, offset});
        }
        std::array<Ranked, TopK> matches{};
        for (auto group : groups) {
            if (!group.reference) break;
            auto info = data.data() + group.reference;
            unsigned offset = records + readBigEndian(info + 8, 2) * 10;
            unsigned end = offset + readBigEndian(info + 10, 2) * 10;
            for (; offset < end; offset += 10) {
                auto item = data.data() + offset;
                auto signature = readShape(item);
                auto ordinal = readBigEndian(item + 8, 2);
                auto score = shapeDistance(shape, tolerant, signature);
                keep(matches, {score, ordinal, ordinal + 1});
            }
        }
        auto old = c.recognize(strokes);
        std::array<Ranked, TopK> combined{};
        unsigned used = 0;
        for (unsigned i = 0; i < 3 && old[i].character; ++i) combined[used++] = old[i];
        for (auto alternative : matches) {
            if (!alternative.reference || used == TopK) break;
            auto label = character(alternative.character, c);
            if (std::none_of(combined.begin(), combined.begin() + used, [&](Ranked item) {
                return item.character == label;
            })) combined[used++] = {alternative.score, label, 0};
        }
        for (unsigned i = 3; i < TopK && used < TopK && old[i].character; ++i) {
            if (std::none_of(combined.begin(), combined.begin() + used, [&](Ranked item) {
                return item.character == old[i].character;
            })) combined[used++] = old[i];
        }
        return combined;
    }

private:
    unsigned prefix(unsigned index) const { return readBigEndian(data.data() + 8 + 2 * index, 2); }

    unsigned character(unsigned ordinal, const Dictionary& c) const {
        unsigned left = 0, right = data[6] + 1;
        while (right - left > 1) {
            unsigned mid = (left + right) / 2;
            if (prefix(mid) <= ordinal) left = mid; else right = mid;
        }
        return c.character(left, ordinal - prefix(left));
    }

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
                                       const std::vector<Stroke>& query, bool adaptive = false) {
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
    if (adaptive && weakPrimary(primary)) return supplementWeak(second, query, primary, ceiling);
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
    return appendDistinct(recognizeTiered(primary, secondary, query, true), best);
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
        bool level1 = argc == 6 && std::string(argv[4]) == "--level1";
        bool adaptive = argc == 7 && std::string(argv[4]) == "--adaptive";
        bool ten = argc == 7 && std::string(argv[4]) == "--ten";
        bool tiered = ten || adaptive || (argc == 7 && std::string(argv[4]) == "--tiered");
        if (argc != 4 && argc != 5 && !level1 && !tiered) {
            throw std::runtime_error("Usage: benchmark lib-B.bin lib-C.bin queries.bin "
                                     "[shapes.bin|--repair|--fast-edit|--level1 lib-C-Level1.bin"
                                     "|--tiered lib-C-Level1.bin lib-C-Level2.bin"
                                     "|--adaptive lib-C-Level1.bin lib-C-Level2.bin"
                                     "|--ten lib-C-Level1.bin lib-C-Level2.bin]");
        }
        Dictionary b(argv[1], 2), c(argv[2], 3);
        bool repair = argc == 5 && std::string(argv[4]) == "--repair";
        bool speed = argc == 5 && std::string(argv[4]) == "--fast-edit";
        std::vector<ShapeIndex> indexes;
        if (argc == 5 && !repair && !speed) indexes.emplace_back(argv[4]);
        std::vector<Dictionary> level1Dictionaries;
        if (level1 || tiered) level1Dictionaries.emplace_back(argv[5], 3);
        if (tiered) level1Dictionaries.emplace_back(argv[6], 3);
        Bytes input = readFile(argv[3]);
        bool connected = !indexes.empty();
        for (std::size_t i = 0, trial = 0; i < input.size(); ++trial) {
            auto query = readStrokes(input, i);
            if (query.empty() || (connected && i + 8 > input.size())) {
                throw std::runtime_error("Invalid query");
            }
            if (ten) {
                const auto& first = level1Dictionaries[0];
                const auto& second = level1Dictionaries[1];
                std::array<Ranked, TopK> original{};
                ExpandedRanks extended{};
                long long nanoseconds[2];
                for (int run = 0; run < 2; ++run) {
                    int mode = (trial + run) % 2;
                    auto start = Clock::now();
                    if (mode == 0) original = recognizeTiered(first, second, query, true);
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
                continue;
            }
            if (speed || tiered) {
                std::array<Ranked, TopK> results[3];
                long long nanoseconds[3];
                for (int run = 0; run < 3; ++run) {
                    int mode = (trial + run) % 3;
                    auto start = Clock::now();
                    if (tiered) {
                        switch (mode) {
                        case 0: results[mode] = recognizeFast(level1Dictionaries[0], query); break;
                        case 1:
                            results[mode] = adaptive
                                ? recognizeTiered(level1Dictionaries[0], level1Dictionaries[1], query)
                                : recognizeFast(c, query);
                            break;
                        case 2:
                            results[mode] = recognizeTiered(level1Dictionaries[0], level1Dictionaries[1], query, adaptive);
                            break;
                        }
                    } else {
                        switch (mode) {
                        case 0: results[mode] = c.recognize(query); break;
                        case 1: results[mode] = mergeCandidates(c.recognize(query), c.alternative(query, false, true)); break;
                        case 2: results[mode] = recognizeFast(c, query); break;
                        }
                    }
                    nanoseconds[mode] = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - start).count();
                }
                for (int mode = 0; mode < 3; ++mode) {
                    for (auto match : results[mode]) std::cout << match.character << ' ';
                    std::cout << nanoseconds[mode] << (mode == 2 ? '\n' : ' ');
                }
                continue;
            }
            if (repair) {
                auto repaired = readStrokes(input, i);
                const auto& variant = repaired.empty() ? query : repaired;
                std::array<Ranked, TopK> results[4];
                long long nanoseconds[4];
                for (int run = 0; run < 4; ++run) {
                    int mode = (trial + run) % 4;
                    auto start = Clock::now();
                    auto baseline = c.recognize(query);
                    switch (mode) {
                    case 0: results[mode] = baseline; break;
                    case 1: results[mode] = repaired.empty() ? baseline :
                        mergeCandidates(baseline, c.alternative(repaired, true, false)); break;
                    case 2: results[mode] = mergeCandidates(baseline, c.alternative(query, false, true)); break;
                    case 3: results[mode] = mergeCandidates(baseline, c.alternative(variant, !repaired.empty(), true)); break;
                    }
                    nanoseconds[mode] = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - start).count();
                }
                for (int mode = 0; mode < 4; ++mode) {
                    for (auto match : results[mode]) std::cout << match.character << ' ';
                    std::cout << nanoseconds[mode] << (mode == 3 ? '\n' : ' ');
                }
                continue;
            }
            Shape shape = 0;
            if (connected) {
                shape = readShape(input.data() + i);
                i += 8;
            }
            std::array<Ranked, TopK> results[2];
            long long nanoseconds[2];
            for (int run = 0; run < 2; ++run) {
                int mode = (trial + run) % 2;
                auto start = Clock::now();
                if (level1) {
                    results[mode] = recognizeFast(mode == 0 ? c : level1Dictionaries[0], query);
                } else if (connected && mode == 1) {
                    results[mode] = indexes[0].recognize(shape, query, c);
                } else {
                    results[mode] = (mode == 0 && !connected ? b : c).recognize(query);
                }
                nanoseconds[mode] = std::chrono::duration_cast<std::chrono::nanoseconds>(Clock::now() - start).count();
            }
            for (int mode = 0; mode < 2; ++mode) {
                for (const auto& match : results[mode]) std::cout << match.character << ' ';
                std::cout << nanoseconds[mode] << (mode == 0 ? ' ' : '\n');
            }
        }
        return 0;
    } catch (const std::exception& error) {
        std::cerr << error.what() << '\n';
        return 1;
    }
}
