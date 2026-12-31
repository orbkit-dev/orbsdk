// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// Sockets with the flags of a newer FreeBSD, and a server found by its name. doc-20.
#include "check.h"

#include <arpa/inet.h>
#include <cerrno>
#include <cstring>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <sys/socket.h>
#include <initializer_list>
#include <unistd.h>

extern "C" int sceNetGetDnsInfo(struct in_addr servers[2], int flags);

namespace {
// The descriptor does not wait. The numbers are for the log: a kernel may refuse to tell them.
bool configured(int fd) {
  if (fd < 0) { say("     no descriptor: errno %d", errno); return false; }
  errno = 0;
  const int descriptor = fcntl(fd, F_GETFD), first = errno, file = fcntl(fd, F_GETFL), second = errno;
  say("     F_GETFD %d (errno %d), F_GETFL 0x%x (errno %d)", descriptor, first, file, second);
  return file != -1 && (file & O_NONBLOCK);
}

void flags() {
  constexpr int Both = SOCK_CLOEXEC | SOCK_NONBLOCK;
  const int listener = socket(AF_INET, SOCK_STREAM | Both, 0);
  check(configured(listener), "socket takes SOCK_CLOEXEC and SOCK_NONBLOCK");

  int two[2] = {-1, -1};
  char byte = 0;
  check(socketpair(AF_UNIX, SOCK_STREAM | Both, 0, two) == 0 && configured(two[0]) && configured(two[1]) &&
        write(two[0], "x", 1) == 1 && read(two[1], &byte, 1) == 1 && byte == 'x', "socketpair takes them");
  for (int fd : two) if (fd >= 0) close(fd);

  two[0] = two[1] = -1;
  check(pipe2(two, O_CLOEXEC | O_NONBLOCK) == 0 && configured(two[0]) && configured(two[1]) &&
        read(two[0], &byte, 1) == -1 && errno == EAGAIN, "pipe2, and a read that does not wait");
  for (int fd : two) if (fd >= 0) close(fd);

  sockaddr_in at = {};
  socklen_t size = sizeof at;
  at.sin_family = AF_INET;
  at.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  auto* address = reinterpret_cast<sockaddr*>(&at);
  const int client = socket(AF_INET, SOCK_STREAM, 0);
  int server = -1;
  if (bind(listener, address, size) == 0 && listen(listener, 1) == 0 && getsockname(listener, address, &size) == 0 &&
      connect(client, address, size) == 0)
    for (int i = 0; i < 1000 && (server = accept4(listener, nullptr, nullptr, Both)) < 0 && errno == EAGAIN; ++i) usleep(1000);
  check(configured(server), "accept4");
  for (int fd : {listener, client, server}) if (fd >= 0) close(fd);
}

int look_up(const char* name) {
  addrinfo hints = {}, *found = nullptr;
  hints.ai_socktype = SOCK_STREAM;
  const int rc = getaddrinfo(name, "80", &hints, &found);
  if (rc == 0) freeaddrinfo(found);
  return rc;
}

void names() {
  check(look_up("127.0.0.1") == 0, "getaddrinfo of a number");
  in_addr servers[2] = {};
  if (sceNetGetDnsInfo(servers, 0) < 0 || servers[0].s_addr == 0) {
    say("     no network: a name is not looked up");
    return;
  }
  const int rc = look_up("example.com");
  if (rc) say("     example.com: %s", gai_strerror(rc));
  check(rc == 0, "getaddrinfo finds a server by its name");
  check(look_up("nothing.invalid") != 0, "and not one that does not exist");
}
}  // namespace

void test_network() {
  flags();
  names();
}
