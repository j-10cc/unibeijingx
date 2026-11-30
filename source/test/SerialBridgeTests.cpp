// Real local TCP/FIFO regression; no Newton/Dock or simulator needed.
#include "../main/Encoding/ncx/delivery/SerialBridge.h"
#include <arpa/inet.h>
#include <atomic>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <filesystem>
#include <iostream>
#include <poll.h>
#include <sys/stat.h>
#include <thread>
#include <unistd.h>
#include <vector>
using ubxdelivery::SerialBridge;
static unsigned checks = 0;
static void ck(bool ok, const char *label) {
  if (!ok) {
    std::cerr << "FAIL " << label << "\n";
    exit(1);
  }
  checks++;
  std::cout << "PASS " << label << std::endl;
}
static int connectTo(unsigned short port) {
  int fd = socket(AF_INET, SOCK_STREAM, 0);
  sockaddr_in a{};
  a.sin_family = AF_INET;
  a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  a.sin_port = htons(port);
  ck(connect(fd, (sockaddr *)&a, sizeof(a)) == 0,
     "loopback serial connection succeeds");
  timeval timeout{10, 0};
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
  return fd;
}
static bool rejects(const std::string &dir, unsigned short port) {
  try {
    SerialBridge bridge(dir, port);
    return false;
  } catch (const std::exception &) {
    return true;
  }
}
int main(int argc, char **argv) {
  ck(argc == 2, "isolated directory supplied");
  std::string root = argv[1];
  std::filesystem::create_directories(root);
  {
    std::string dir = root + "/normal";
    SerialBridge bridge(dir, 0);
    int input = open((dir + "/ExtrSerPortSend").c_str(), O_RDWR | O_NONBLOCK),
        output = open((dir + "/ExtrSerPortRecv").c_str(), O_RDWR | O_NONBLOCK);
    struct stat st;
    fstat(input, &st);
    ck(S_ISFIFO(st.st_mode) && (st.st_mode & 0777) == 0600,
       "FIFOs are private 0600");
    std::atomic<bool> stop{false};
    std::atomic<int> connections{0};
    std::thread run([&] {
      bridge.serve([&](const auto &s) {
        if (s.state == "serial-client-connected")
          connections++;
      });
    });
    std::thread peer([&] {
      std::vector<char> pending;
      char bytes[4096];
      while (!stop) {
        pollfd fds[] = {{input, POLLIN, 0},
                        {output, short(pending.empty() ? 0 : POLLOUT), 0}};
        poll(fds, 2, 20);
        if (fds[0].revents & POLLIN) {
          ssize_t n = read(input, bytes, sizeof(bytes));
          if (n > 0)
            pending.insert(pending.end(), bytes, bytes + n);
        }
        if (fds[1].revents & POLLOUT) {
          ssize_t n = write(output, pending.data(), pending.size());
          if (n > 0)
            pending.erase(pending.begin(), pending.begin() + n);
        }
      }
    });
    for (size_t size : {size_t(262144), size_t(3 * 1048576), size_t(17)}) {
      int fd = connectTo(bridge.port);
      std::vector<char> sent(size), received(size);
      for (size_t i = 0; i < size; i++)
        sent[i] = char(i * 31);
      std::thread sender([&] {
        size_t offset = 0;
        while (offset < size) {
          ssize_t n = send(fd, sent.data() + offset, size - offset, 0);
          if (n <= 0)
            break;
          offset += n;
        }
        ck(offset == size, "all serial bytes sent under backpressure");
      });
      size_t offset = 0;
      while (offset < size) {
        ssize_t n = recv(fd, received.data() + offset, size - offset, 0);
        if (n <= 0)
          break;
        offset += n;
      }
      sender.join();
      ck(offset == size && sent == received,
         "all bytes roundtrip including binary values");
      close(fd);
      usleep(100000);
    }
    ck(connections == 3,
       "bridge accepts reconnections without protocol replay");
    int idle = connectTo(bridge.port);
    auto start = std::chrono::steady_clock::now();
    bridge.stop();
    run.join();
    ck(std::chrono::steady_clock::now() - start < std::chrono::seconds(1),
       "stop wakes an active bridge promptly");
    close(idle);
    stop = true;
    peer.join();
    close(input);
    close(output);
  }
  {
    std::string dir = root + "/busy";
    std::filesystem::create_directories(dir);
    std::string path = dir + "/ExtrSerPortSend";
    mkfifo(path.c_str(), 0600);
    int pipe = open(path.c_str(), O_RDWR | O_NONBLOCK);
    write(pipe, "preserve", 8);
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    sockaddr_in a{};
    a.sin_family = AF_INET;
    a.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    ck(bind(fd, (sockaddr *)&a, sizeof(a)) == 0,
       "busy-port fixture reserves loopback port");
    listen(fd, 1);
    socklen_t n = sizeof(a);
    getsockname(fd, (sockaddr *)&a, &n);
    ck(rejects(dir, ntohs(a.sin_port)), "occupied port refuses");
    char buffer[20];
    ck(read(pipe, buffer, sizeof(buffer)) == 8 &&
           !memcmp(buffer, "preserve", 8),
       "busy port does not consume existing FIFO data");
    close(pipe);
    close(fd);
  }
  {
    std::string dir = root + "/lock";
    SerialBridge first(dir, 0);
    int fd = open((dir + "/ExtrSerPortSend").c_str(), O_RDWR | O_NONBLOCK);
    write(fd, "preserve", 8);
    ck(rejects(dir, 0),
       "same pipe directory refuses a second bridge on another port");
    char b[20];
    ck(read(fd, b, sizeof(b)) == 8,
       "pipe lock prevents stale-frame drain by second bridge");
    close(fd);
  }
  {
    std::string dir = root + "/bad";
    std::filesystem::create_directories(dir);
    int fd = open((dir + "/ExtrSerPortRecv").c_str(), O_CREAT | O_RDWR, 0600);
    write(fd, "preserve", 8);
    close(fd);
    ck(rejects(dir, 0), "ordinary file is never opened as a FIFO");
    ck(std::filesystem::file_size(dir + "/ExtrSerPortRecv") == 8,
       "ordinary file stays intact");
    std::filesystem::remove(dir + "/ExtrSerPortRecv");
    symlink("/dev/null", (dir + "/ExtrSerPortRecv").c_str());
    ck(rejects(dir, 0), "symlink pipe refuses");
  }
  printf("%u serial bridge checks passed\n", checks);
}
