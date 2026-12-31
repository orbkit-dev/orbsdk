// Copyright (c) 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
//
// What the console's kernel refuses about descriptors. fcntl() and ioctl() cannot change a socket's flags, so a socket
// stops waiting through SO_NBIO; close-on-exec does not exist. SOCK_CLOEXEC and SOCK_NONBLOCK are refused in socket()
// and socketpair() by the PlayStation 4, whose driver wraps these two. No kernel has accept4() or pipe2(). doc-20.
#include <errno.h>
#include <fcntl.h>
#include <stdarg.h>
#include <sys/filio.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <unistd.h>

#define FLAGS   (SOCK_CLOEXEC|SOCK_NONBLOCK)
#define SO_NBIO 0x1200   // Sony's, for SOL_SOCKET

int _fcntl(int, int, ...);
int _ioctl(int, unsigned long, ...);

int __real_socket(int, int, int);
int __real_socketpair(int, int, int, int*);

static int
wait_on_socket(int fd, int yes)
{
  const int e = errno, no = !yes;
  if(setsockopt(fd, SOL_SOCKET, SO_NBIO, &no, sizeof(no)) != 0) {
    errno = e;
    return -1;
    }
  return 0;
}

int
fcntl(int fd, int command, ...)
{
  va_list ap;
  va_start(ap, command);
  const long argument = va_arg(ap, long);
  va_end(ap);
  // A title cannot start a program, so every descriptor is closed when one starts.
  if(command == F_SETFD || command == F_GETFD)
    return _fcntl(fd, F_GETFL) < 0 ? -1 : command == F_GETFD ? FD_CLOEXEC : 0;
  const int rc = _fcntl(fd, command, argument);
  if(rc == -1 && command == F_SETFL && errno == EACCES)
    return wait_on_socket(fd, (argument&O_NONBLOCK) == 0);
  return rc;
}

int
ioctl(int fd, unsigned long request, ...)
{
  va_list ap;
  va_start(ap, request);
  void* argument = va_arg(ap, void*);
  va_end(ap);
  const int rc = _ioctl(fd, request, argument);
  if(rc == -1 && request == FIONBIO && errno == EACCES)
    return wait_on_socket(fd, *(const int*)argument == 0);
  return rc;
}

static int
configure(int fd, int nonblock)
{
  if(!nonblock)
    return 0;
  const int flags = fcntl(fd, F_GETFL);
  return flags < 0 ? -1 : fcntl(fd, F_SETFL, flags|O_NONBLOCK);
}

static int
pair(int rc, int fds[2], int nonblock)
{
  if(rc != 0)
    return rc;
  if(configure(fds[0], nonblock) == 0 && configure(fds[1], nonblock) == 0)
    return 0;
  const int e = errno;
  close(fds[0]);
  close(fds[1]);
  errno = e;
  return -1;
}

static int
one(int fd, int type)
{
  if(fd < 0 || configure(fd, type&SOCK_NONBLOCK) == 0)
    return fd;
  const int e = errno;
  close(fd);
  errno = e;
  return -1;
}

int
accept4(int s, struct sockaddr* restrict address, socklen_t* restrict length, int flags)
{
  if((flags & ~FLAGS) != 0) {
    errno = EINVAL;
    return -1;
    }
  return one(accept(s, address, length), flags);
}

int
pipe2(int fds[2], int flags)
{
  if((flags & ~(O_CLOEXEC|O_NONBLOCK)) != 0) {
    errno = EINVAL;
    return -1;
    }
  return pair(pipe(fds), fds, flags&O_NONBLOCK);
}

#if defined(__ORBIS__)
int
__wrap_socket(int domain, int type, int protocol)
{
  return one(__real_socket(domain, type & ~FLAGS, protocol), type);
}

int
__wrap_socketpair(int domain, int type, int protocol, int fds[2])
{
  return pair(__real_socketpair(domain, type & ~FLAGS, protocol, fds), fds, type&SOCK_NONBLOCK);
}
#endif
