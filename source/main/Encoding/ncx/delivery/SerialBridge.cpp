// Copyright 2026 UniBeijingX contributors. Apache-2.0.
#include "SerialBridge.h"
#include <algorithm>
#include <arpa/inet.h>
#include <cerrno>
#include <chrono>
#include <cstring>
#include <fcntl.h>
#include <filesystem>
#include <netinet/tcp.h>
#include <poll.h>
#include <stdexcept>
#include <sys/file.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>
#include <vector>
namespace ubxdelivery {
static void need(bool ok, const std::string &message) {
  if (!ok)
    throw std::runtime_error(message);
}
static void descriptor(int fd) {
  need(fd >= 0, "Cannot open serial transport");
  fcntl(fd, F_SETFD, FD_CLOEXEC);
  fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK);
}
static void validateFIFO(const std::string &p) {
  struct stat st;
  if (lstat(p.c_str(), &st) < 0) {
    need(errno == ENOENT, "Cannot inspect named pipe");
    return;
  }
  need(S_ISFIFO(st.st_mode) && st.st_uid == geteuid() && !(st.st_mode & 0077),
       "Not a private named pipe: " + p);
}
SerialBridge::SerialBridge(const std::string &directory,
                           unsigned short requestedPort) {
  try {
    listener = socket(AF_INET, SOCK_STREAM, 0);
    descriptor(listener);
    int on = 1;
    setsockopt(listener, SOL_SOCKET, SO_REUSEADDR, &on, sizeof(on));
    sockaddr_in address{};
    address.sin_family = AF_INET;
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    address.sin_port = htons(requestedPort);
    need(bind(listener, (sockaddr *)&address, sizeof(address)) == 0,
         "Local serial port is occupied; stop the other bridge first");
    need(listen(listener, 1) == 0, "Cannot listen on local serial port");
    socklen_t size = sizeof(address);
    need(getsockname(listener, (sockaddr *)&address, &size) == 0,
         "Cannot inspect local port");
    port = ntohs(address.sin_port);
    std::filesystem::create_directories(directory);
    std::string lock = directory + "/.UBXSerialBridge.lock";
    lockFD =
        open(lock.c_str(), O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0600);
    need(lockFD >= 0, "Cannot reserve serial pipes");
    struct stat st;
    need(fstat(lockFD, &st) == 0 && S_ISREG(st.st_mode) &&
             st.st_uid == geteuid() && !(st.st_mode & 0077),
         "Invalid serial pipe lock");
    need(flock(lockFD, LOCK_EX | LOCK_NB) == 0,
         "Serial pipes are already used by another bridge");
    std::string paths[] = {directory + "/ExtrSerPortSend",
                           directory + "/ExtrSerPortRecv"};
    for (const auto &p : paths)
      validateFIFO(p);
    int *fds[] = {&sendFD, &recvFD};
    for (int i = 0; i < 2; i++) {
      if (mkfifo(paths[i].c_str(), 0600) < 0)
        need(errno == EEXIST, "Cannot create named pipe");
      validateFIFO(paths[i]);
      *fds[i] =
          open(paths[i].c_str(), O_RDWR | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC);
      need(*fds[i] >= 0 && fstat(*fds[i], &st) == 0 && S_ISFIFO(st.st_mode) &&
               st.st_uid == geteuid() && !(st.st_mode & 0077),
           "Cannot open private named pipe");
    }
    need(socketpair(AF_UNIX, SOCK_STREAM, 0, wakeFD) == 0,
         "Cannot initialize bridge stop signal");
    descriptor(wakeFD[0]);
    descriptor(wakeFD[1]);
    drain();
  } catch (...) {
    closeAll();
    throw;
  }
}
void SerialBridge::drain() {
  char bytes[65536];
  for (int fd : {sendFD, recvFD})
    while (read(fd, bytes, sizeof(bytes)) > 0) {
    }
}
void SerialBridge::closeAll() {
  for (int *fd : {&listener, &sendFD, &recvFD, &lockFD, &wakeFD[0], &wakeFD[1]})
    if (*fd >= 0) {
      close(*fd);
      *fd = -1;
    }
}
SerialBridge::~SerialBridge() { closeAll(); }
void SerialBridge::stop() {
  stopping = true;
  if (wakeFD[1] >= 0) {
    char byte = 1;
    send(wakeFD[1], &byte, 1, MSG_DONTWAIT);
  }
}
void SerialBridge::serve(
    const std::function<void(const BridgeState &)> &update) {
  const size_t limit = 1048576;
  update({"listening"});
  while (!stopping) {
    pollfd waiting[] = {{listener, POLLIN, 0}, {wakeFD[0], POLLIN, 0}};
    int ready = poll(waiting, 2, 250);
    if (ready < 0) {
      if (errno == EINTR)
        continue;
      throw std::runtime_error("Serial listener failed");
    }
    if (stopping)
      break;
    if (!(waiting[0].revents & POLLIN))
      continue;
    int client = accept(listener, nullptr, nullptr);
    if (client < 0)
      continue;
    descriptor(client);
    int on = 1;
    setsockopt(client, SOL_SOCKET, SO_NOSIGPIPE, &on, sizeof(on));
    setsockopt(client, IPPROTO_TCP, TCP_NODELAY, &on, sizeof(on));
    std::vector<char> toNCX, toNewton;
    BridgeState state{"serial-client-connected"};
    update(state);
    auto last = std::chrono::steady_clock::now();
    while (!stopping) {
      pollfd fds[] = {{client,
                       short((toNCX.size() < limit ? POLLIN : 0) |
                             (toNewton.empty() ? 0 : POLLOUT)),
                       0},
                      {sendFD, short(toNCX.empty() ? 0 : POLLOUT), 0},
                      {recvFD, short(toNewton.size() < limit ? POLLIN : 0), 0},
                      {wakeFD[0], POLLIN, 0}};
      int count = poll(fds, 4, 250);
      if (count < 0) {
        if (errno == EINTR)
          continue;
        break;
      }
      if (stopping)
        break;
      if (fds[0].revents & (POLLERR | POLLNVAL))
        break;
      char bytes[65536];
      bool disconnected = false;
      if (fds[0].revents & (POLLIN | POLLHUP)) {
        ssize_t n = recv(client, bytes,
                         std::min(sizeof(bytes), limit - toNCX.size()), 0);
        if (n > 0) {
          toNCX.insert(toNCX.end(), bytes, bytes + n);
          state.newtonBytes += n;
        } else if (n == 0 || (errno != EAGAIN && errno != EINTR))
          disconnected = true;
      }
      if (disconnected)
        break;
      if (fds[2].revents & POLLIN) {
        ssize_t n = read(recvFD, bytes,
                         std::min(sizeof(bytes), limit - toNewton.size()));
        if (n > 0) {
          toNewton.insert(toNewton.end(), bytes, bytes + n);
          state.ncxBytes += n;
        }
      }
      if (fds[1].revents & POLLOUT) {
        ssize_t n = write(sendFD, toNCX.data(), toNCX.size());
        if (n > 0)
          toNCX.erase(toNCX.begin(), toNCX.begin() + n);
        else if (n < 0 && errno != EAGAIN && errno != EINTR)
          break;
      }
      if (fds[0].revents & POLLOUT) {
        ssize_t n = send(client, toNewton.data(), toNewton.size(), 0);
        if (n > 0)
          toNewton.erase(toNewton.begin(), toNewton.begin() + n);
        else if (n < 0 && errno != EAGAIN && errno != EINTR)
          break;
      }
      if (std::chrono::steady_clock::now() - last > std::chrono::seconds(1)) {
        update(state);
        last = std::chrono::steady_clock::now();
      }
    }
    close(client);
    drain();
    if (!stopping)
      update({"listening"});
  }
  update({"stopped"});
}
} // namespace ubxdelivery
