// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#pragma once
#include <atomic>
#include <cstdint>
#include <functional>
#include <string>
namespace ubxdelivery {
struct BridgeState {
  std::string state;
  uint64_t newtonBytes = 0, ncxBytes = 0;
};
class SerialBridge {
  int listener = -1, sendFD = -1, recvFD = -1, lockFD = -1,
      wakeFD[2] = {-1, -1};
  std::atomic<bool> stopping{false};
  void closeAll();
  void drain();

public:
  unsigned short port = 0;
  explicit SerialBridge(const std::string &directory,
                        unsigned short requestedPort);
  ~SerialBridge();
  SerialBridge(const SerialBridge &) = delete;
  SerialBridge &operator=(const SerialBridge &) = delete;
  void stop();
  void serve(const std::function<void(const BridgeState &)> &update);
};
} // namespace ubxdelivery
