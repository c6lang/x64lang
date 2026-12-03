/* net_echo.c — end-to-end TCP fixture for the X64_ENABLE_NET wasm build.
 *
 * usage: net_echo <port>
 *
 * Connect to 127.0.0.1:<port>, send the four bytes "ping", read four bytes
 * back, and exit 0 only if the echo is byte-exact.  Static, no-pie so the
 * x64lang lifter sees the same plain ET_EXEC shape as the other fixtures.
 */
#include <arpa/inet.h>
#include <netinet/in.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/socket.h>
#include <unistd.h>

static int read_full(int fd, unsigned char *buf, int len)
{
    int got = 0;

    while (got < len) {
        ssize_t n = recvfrom(fd, buf + got, (size_t)(len - got), 0, NULL, NULL);
        if (n <= 0)
            break;
        got += (int)n;
    }
    return got;
}

int main(int argc, char **argv)
{
    struct sockaddr_in sa;
    char *end = NULL;
    long port;
    socklen_t optlen;
    int fd;
    int soerror = -1;
    unsigned char buf[4];

    if (argc != 2)
        return 2;
    port = strtol(argv[1], &end, 10);
    if (end == argv[1] || *end != '\0' || port <= 0 || port > 65535)
        return 2;

    fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0)
        return 3;

    memset(&sa, 0, sizeof sa);
    sa.sin_family = AF_INET;
    sa.sin_port = htons((uint16_t)port);
    sa.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd, (struct sockaddr *)&sa, sizeof sa) != 0)
        return 4;

    /* Exercise getsockopt(55): a connected TCP socket reports SO_ERROR 0. */
    optlen = sizeof soerror;
    if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soerror, &optlen) != 0 ||
        soerror != 0)
        return 5;

    /* libc send() is sendto(44) with a null destination. */
    if (sendto(fd, "ping", 4, 0, NULL, 0) != 4)
        return 6;
    if (read_full(fd, buf, 4) != 4 || memcmp(buf, "ping", 4) != 0)
        return 7;

    close(fd);
    (void)write(1, "net_echo: ok\n", 13);
    return 0;
}
