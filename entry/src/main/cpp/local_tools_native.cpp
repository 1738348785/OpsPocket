#include "local_tools_native.h"

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <ifaddrs.h>
#include <net/if.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/ip_icmp.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/statvfs.h>
#include <sys/types.h>
#include <sys/utsname.h>
#include <unistd.h>

#include <openssl/asn1.h>
#include <openssl/bio.h>
#include <openssl/bn.h>
#include <openssl/evp.h>
#include <openssl/objects.h>
#include <openssl/pem.h>
#include <openssl/x509.h>
#include <openssl/x509v3.h>

#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstring>
#include <memory>
#include <string>
#include <unordered_set>
#include <vector>

namespace opspocket_local {

namespace {

std::string getNapiStringArg(napi_env env, napi_value val) {
    if (val == nullptr) {
        return "";
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, val, &type) != napi_ok || type != napi_string) {
        return "";
    }
    size_t len = 0;
    if (napi_get_value_string_utf8(env, val, nullptr, 0, &len) != napi_ok || len == 0) {
        return "";
    }
    std::string out(len, '\0');
    size_t copied = 0;
    napi_get_value_string_utf8(env, val, &out[0], len + 1, &copied);
    out.resize(copied);
    return out;
}

void setPropString(napi_env env, napi_value obj, const char* key, const std::string& val) {
    napi_value v = nullptr;
    napi_create_string_utf8(env, val.c_str(), val.size(), &v);
    napi_set_named_property(env, obj, key, v);
}

void setPropInt64(napi_env env, napi_value obj, const char* key, int64_t val) {
    napi_value v = nullptr;
    napi_create_int64(env, val, &v);
    napi_set_named_property(env, obj, key, v);
}

void setPropDouble(napi_env env, napi_value obj, const char* key, double val) {
    napi_value v = nullptr;
    napi_create_double(env, val, &v);
    napi_set_named_property(env, obj, key, v);
}

void setPropBool(napi_env env, napi_value obj, const char* key, bool val) {
    napi_value v = nullptr;
    napi_get_boolean(env, val, &v);
    napi_set_named_property(env, obj, key, v);
}

double elapsedMsDouble(const std::chrono::steady_clock::time_point& start) {
    auto us = std::chrono::duration_cast<std::chrono::microseconds>(
        std::chrono::steady_clock::now() - start
    ).count();
    if (us <= 0) {
        return 0.0;
    }
    return std::round(static_cast<double>(us) / 10.0) / 100.0;
}

std::string sockaddrToIp(const struct sockaddr* sa) {
    if (sa == nullptr) {
        return "";
    }
    char buf[INET6_ADDRSTRLEN] = {0};
    if (sa->sa_family == AF_INET) {
        const auto* sin = reinterpret_cast<const struct sockaddr_in*>(sa);
        if (inet_ntop(AF_INET, &sin->sin_addr, buf, sizeof(buf)) != nullptr) {
            return std::string(buf);
        }
    } else if (sa->sa_family == AF_INET6) {
        const auto* sin6 = reinterpret_cast<const struct sockaddr_in6*>(sa);
        if (inet_ntop(AF_INET6, &sin6->sin6_addr, buf, sizeof(buf)) != nullptr) {
            return std::string(buf);
        }
    }
    return "";
}

uint16_t computeIcmpChecksum(const void* data, size_t len) {
    uint32_t sum = 0;
    const auto* ptr = static_cast<const uint8_t*>(data);
    while (len > 1) {
        uint16_t word = static_cast<uint16_t>(ptr[0] << 8) | ptr[1];
        sum += word;
        ptr += 2;
        len -= 2;
    }
    if (len == 1) {
        sum += static_cast<uint16_t>(ptr[0] << 8);
    }
    while ((sum >> 16) != 0) {
        sum = (sum & 0xFFFFU) + (sum >> 16);
    }
    return htons(static_cast<uint16_t>(~sum));
}

struct TcpAttemptResult {
    bool connected = false;
    bool refused = false;
    int lastErr = 0;
    double latencyMs = 0.0;
    std::string resolvedIp;
    std::string banner;
};

TcpAttemptResult probeTcpAddress(
    const struct addrinfo* rp,
    int timeoutMs,
    bool grabBanner
) {
    TcpAttemptResult out;
    out.resolvedIp = sockaddrToIp(rp->ai_addr);
    auto start = std::chrono::steady_clock::now();

    int fd = socket(rp->ai_family, SOCK_STREAM, rp->ai_protocol);
    if (fd < 0) {
        out.lastErr = errno;
        out.latencyMs = elapsedMsDouble(start);
        return out;
    }

    int oldFlags = fcntl(fd, F_GETFL, 0);
    if (oldFlags >= 0) {
        fcntl(fd, F_SETFL, oldFlags | O_NONBLOCK);
    }

    int rc = connect(fd, rp->ai_addr, rp->ai_addrlen);
    if (rc == 0) {
        out.connected = true;
    } else if (errno == EINPROGRESS) {
        struct pollfd pfd {};
        pfd.fd = fd;
        pfd.events = POLLOUT;
        int pr = poll(&pfd, 1, timeoutMs);
        if (pr == 0) {
            out.lastErr = ETIMEDOUT;
        } else if (pr < 0) {
            out.lastErr = errno;
        } else {
            int soErr = 0;
            socklen_t len = sizeof(soErr);
            if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len) == 0 && soErr == 0) {
                out.connected = true;
            } else {
                out.lastErr = (soErr != 0) ? soErr : ECONNREFUSED;
                out.refused = (out.lastErr == ECONNREFUSED);
            }
        }
    } else {
        out.lastErr = errno;
        out.refused = (out.lastErr == ECONNREFUSED);
    }

    out.latencyMs = elapsedMsDouble(start);

    if (out.connected && grabBanner) {
        struct pollfd rpfd {};
        rpfd.fd = fd;
        rpfd.events = POLLIN;
        if (poll(&rpfd, 1, 180) > 0 && (rpfd.revents & POLLIN) != 0) {
            char buf[160] = {0};
            ssize_t n = recv(fd, buf, sizeof(buf) - 1, 0);
            if (n > 0) {
                for (ssize_t i = 0; i < n; ++i) {
                    unsigned char ch = static_cast<unsigned char>(buf[i]);
                    if (ch >= 32 && ch <= 126) {
                        out.banner.push_back(static_cast<char>(ch));
                    } else if (ch == '\r' || ch == '\n') {
                        break;
                    }
                }
            }
        }
    }

    close(fd);
    return out;
}

bool isAddrRoutable(const struct addrinfo* rp) {
    if (rp == nullptr || rp->ai_addr == nullptr) {
        return false;
    }
    struct sockaddr_storage ss {};
    std::memcpy(&ss, rp->ai_addr, rp->ai_addrlen);
    if (ss.ss_family == AF_INET) {
        auto* sin = reinterpret_cast<struct sockaddr_in*>(&ss);
        if (sin->sin_port == 0) {
            sin->sin_port = htons(80);
        }
    } else if (ss.ss_family == AF_INET6) {
        auto* sin6 = reinterpret_cast<struct sockaddr_in6*>(&ss);
        if (sin6->sin6_port == 0) {
            sin6->sin6_port = htons(80);
        }
    }
    int fd = socket(rp->ai_family, SOCK_DGRAM, 0);
    if (fd < 0) {
        return false;
    }
    bool ok = (connect(fd, reinterpret_cast<const struct sockaddr*>(&ss), rp->ai_addrlen) == 0);
    close(fd);
    return ok;
}

bool isInstantUnreachableErr(int errNo) {
    return errNo == ENETUNREACH || errNo == EHOSTUNREACH || errNo == EAFNOSUPPORT || errNo == EADDRNOTAVAIL;
}

TcpAttemptResult probeTcpAddrList(
    const struct addrinfo* list,
    int timeoutMs,
    bool grabBanner
) {
    std::vector<const struct addrinfo*> candidates;
    const struct addrinfo* firstRoutableV4 = nullptr;
    const struct addrinfo* firstRoutableV6 = nullptr;
    for (const struct addrinfo* rp = list; rp != nullptr; rp = rp->ai_next) {
        if (rp->ai_family == AF_INET && firstRoutableV4 == nullptr && isAddrRoutable(rp)) {
            firstRoutableV4 = rp;
        } else if (rp->ai_family == AF_INET6 && firstRoutableV6 == nullptr && isAddrRoutable(rp)) {
            firstRoutableV6 = rp;
        }
    }
    if (firstRoutableV4 != nullptr) {
        candidates.push_back(firstRoutableV4);
    }
    if (firstRoutableV6 != nullptr) {
        candidates.push_back(firstRoutableV6);
    }
    for (const struct addrinfo* rp = list; rp != nullptr && candidates.size() < 4; rp = rp->ai_next) {
        if (rp == firstRoutableV4 || rp == firstRoutableV6) {
            continue;
        }
        candidates.push_back(rp);
    }

    TcpAttemptResult best;
    bool hasBest = false;
    int lastTriedFamily = AF_UNSPEC;
    for (size_t i = 0; i < candidates.size(); ++i) {
        const struct addrinfo* rp = candidates[i];
        if (hasBest && !isInstantUnreachableErr(best.lastErr) && rp->ai_family == lastTriedFamily) {
            continue;
        }
        TcpAttemptResult cur = probeTcpAddress(rp, timeoutMs, grabBanner);
        lastTriedFamily = rp->ai_family;
        if (cur.connected || cur.refused) {
            return cur;
        }
        if (!hasBest || (isInstantUnreachableErr(best.lastErr) && !isInstantUnreachableErr(cur.lastErr))) {
            best = cur;
            hasBest = true;
        }
    }
    return best;
}

const struct addrinfo* pickPreferredScanAddr(const struct addrinfo* list) {
    const struct addrinfo* firstV4 = nullptr;
    const struct addrinfo* firstRoutableV6 = nullptr;
    for (const struct addrinfo* rp = list; rp != nullptr; rp = rp->ai_next) {
        if (rp->ai_family == AF_INET) {
            if (isAddrRoutable(rp)) {
                return rp;
            }
            if (firstV4 == nullptr) {
                firstV4 = rp;
            }
        } else if (rp->ai_family == AF_INET6 && firstRoutableV6 == nullptr && isAddrRoutable(rp)) {
            firstRoutableV6 = rp;
        }
    }
    if (firstRoutableV6 != nullptr) {
        return firstRoutableV6;
    }
    return firstV4 != nullptr ? firstV4 : list;
}

bool tryIcmpEcho(
    const struct sockaddr_in* dst,
    int timeoutMs,
    uint16_t seq,
    int& outTtl,
    double& outLatencyMs,
    bool& outPermissionDenied,
    std::string& outError
) {
    outTtl = 0;
    outPermissionDenied = false;

    int fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_ICMP);
    if (fd < 0) {
        if (errno == EACCES || errno == EPERM || errno == EPROTONOSUPPORT || errno == EAFNOSUPPORT) {
            outPermissionDenied = true;
        }
        outError = strerror(errno);
        return false;
    }

    int recvTtl = 1;
    setsockopt(fd, IPPROTO_IP, IP_RECVTTL, &recvTtl, sizeof(recvTtl));

    struct timeval tv {};
    tv.tv_sec = timeoutMs / 1000;
    tv.tv_usec = (timeoutMs % 1000) * 1000;
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));

    uint8_t packet[64] = {0};
    auto* hdr = reinterpret_cast<struct icmphdr*>(packet);
    hdr->type = ICMP_ECHO;
    hdr->code = 0;
    hdr->un.echo.id = htons(static_cast<uint16_t>(getpid() & 0xFFFF));
    hdr->un.echo.sequence = htons(seq);
    for (size_t i = sizeof(struct icmphdr); i < sizeof(packet); ++i) {
        packet[i] = static_cast<uint8_t>('0' + (i % 10));
    }
    hdr->checksum = computeIcmpChecksum(packet, sizeof(packet));

    auto start = std::chrono::steady_clock::now();
    ssize_t sent = sendto(
        fd,
        packet,
        sizeof(packet),
        0,
        reinterpret_cast<const struct sockaddr*>(dst),
        sizeof(struct sockaddr_in)
    );
    if (sent < 0) {
        if (errno == EACCES || errno == EPERM) {
            outPermissionDenied = true;
        }
        outError = strerror(errno);
        close(fd);
        return false;
    }

    auto deadline = start + std::chrono::milliseconds(timeoutMs);
    while (true) {
        auto now = std::chrono::steady_clock::now();
        if (now >= deadline) {
            outError = "Request timeout";
            close(fd);
            return false;
        }
        int remainMs = static_cast<int>(
            std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count()
        );
        struct pollfd pfd {};
        pfd.fd = fd;
        pfd.events = POLLIN;
        int pr = poll(&pfd, 1, std::max(1, remainMs));
        if (pr < 0) {
            if (errno == EINTR) {
                continue;
            }
            outError = strerror(errno);
            close(fd);
            return false;
        }
        if (pr == 0) {
            outError = "Request timeout";
            close(fd);
            return false;
        }

        uint8_t recvBuf[256] = {0};
        char ctrlBuf[128] = {0};
        struct sockaddr_in srcAddr {};
        struct iovec iov {};
        iov.iov_base = recvBuf;
        iov.iov_len = sizeof(recvBuf);
        struct msghdr msg {};
        msg.msg_name = &srcAddr;
        msg.msg_namelen = sizeof(srcAddr);
        msg.msg_iov = &iov;
        msg.msg_iovlen = 1;
        msg.msg_control = ctrlBuf;
        msg.msg_controllen = sizeof(ctrlBuf);

        ssize_t rlen = recvmsg(fd, &msg, 0);
        if (rlen < static_cast<ssize_t>(sizeof(struct icmphdr))) {
            outError = (rlen < 0) ? strerror(errno) : "Truncated ICMP reply";
            close(fd);
            return false;
        }

        const auto* reply = reinterpret_cast<const struct icmphdr*>(recvBuf);
        if (reply->type != ICMP_ECHOREPLY) {
            continue;
        }
        if (ntohs(reply->un.echo.sequence) != seq) {
            continue;
        }

        outLatencyMs = elapsedMsDouble(start);
        close(fd);
        for (struct cmsghdr* cmsg = CMSG_FIRSTHDR(&msg); cmsg != nullptr; cmsg = CMSG_NXTHDR(&msg, cmsg)) {
            if (cmsg->cmsg_level == IPPROTO_IP && cmsg->cmsg_type == IP_TTL &&
                cmsg->cmsg_len >= CMSG_LEN(sizeof(int))) {
                std::memcpy(&outTtl, CMSG_DATA(cmsg), sizeof(int));
            }
        }
        return true;
    }
}

struct DnsJob {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string host;
    std::string familyFilter;
    bool ok = false;
    std::string canonicalName;
    std::vector<std::string> addresses;
    std::vector<std::string> families;
    double latencyMs = 0.0;
    std::string error;
};

void executeDnsWork(napi_env /*env*/, void* data) {
    auto* job = static_cast<DnsJob*>(data);
    auto start = std::chrono::steady_clock::now();

    struct addrinfo hints {};
    hints.ai_socktype = SOCK_STREAM;
    hints.ai_flags = AI_CANONNAME;
    if (job->familyFilter == "ipv4") {
        hints.ai_family = AF_INET;
    } else if (job->familyFilter == "ipv6") {
        hints.ai_family = AF_INET6;
    } else {
        hints.ai_family = AF_UNSPEC;
    }

    struct addrinfo* res = nullptr;
    int rc = getaddrinfo(job->host.c_str(), nullptr, &hints, &res);
    job->latencyMs = elapsedMsDouble(start);
    if (rc != 0 || res == nullptr) {
        job->ok = false;
        job->error = std::string("DNS 解析失败: ") + gai_strerror(rc);
        return;
    }

    if (res->ai_canonname != nullptr) {
        job->canonicalName = res->ai_canonname;
    }

    std::unordered_set<std::string> seen;
    for (struct addrinfo* rp = res; rp != nullptr; rp = rp->ai_next) {
        std::string ip = sockaddrToIp(rp->ai_addr);
        if (ip.empty() || !seen.insert(ip).second) {
            continue;
        }
        job->addresses.push_back(ip);
        job->families.push_back(rp->ai_family == AF_INET6 ? "AAAA" : "A");
    }
    freeaddrinfo(res);
    job->ok = !job->addresses.empty();
    if (!job->ok) {
        job->error = "未查询到有效 A/AAAA 记录";
    }
}

void completeDnsWork(napi_env env, napi_status /*status*/, void* data) {
    std::unique_ptr<DnsJob> job(static_cast<DnsJob*>(data));
    napi_value obj = nullptr;
    napi_create_object(env, &obj);
    setPropBool(env, obj, "ok", job->ok);
    setPropString(env, obj, "host", job->host);
    setPropString(env, obj, "canonicalName", job->canonicalName);
    setPropDouble(env, obj, "latencyMs", job->latencyMs);
    setPropString(env, obj, "error", job->error);

    napi_value addrArr = nullptr;
    napi_create_array_with_length(env, job->addresses.size(), &addrArr);
    napi_value famArr = nullptr;
    napi_create_array_with_length(env, job->families.size(), &famArr);
    for (size_t i = 0; i < job->addresses.size(); ++i) {
        napi_value aVal = nullptr, fVal = nullptr;
        napi_create_string_utf8(env, job->addresses[i].c_str(), job->addresses[i].size(), &aVal);
        napi_create_string_utf8(env, job->families[i].c_str(), job->families[i].size(), &fVal);
        napi_set_element(env, addrArr, static_cast<uint32_t>(i), aVal);
        napi_set_element(env, famArr, static_cast<uint32_t>(i), fVal);
    }
    napi_set_named_property(env, obj, "addresses", addrArr);
    napi_set_named_property(env, obj, "families", famArr);

    napi_resolve_deferred(env, job->deferred, obj);
    napi_delete_async_work(env, job->work);
}

struct PingJob {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string host;
    int port = 0;
    int seq = 1;
    int timeoutMs = 2000;

    bool ok = false;
    bool reachable = false;
    std::string usedProtocol;
    std::string resolvedIp;
    int usedPort = 0;
    int ttl = 0;
    double latencyMs = 0.0;
    std::string error;
};

void executePingWork(napi_env /*env*/, void* data) {
    auto* job = static_cast<PingJob*>(data);
    int clampedTimeout = std::max(200, std::min(10000, job->timeoutMs));

    if (job->port > 0) {
        struct addrinfo hints {};
        hints.ai_family = AF_UNSPEC;
        hints.ai_socktype = SOCK_STREAM;
        std::string portStr = std::to_string(job->port);
        struct addrinfo* res = nullptr;
        int rc = getaddrinfo(job->host.c_str(), portStr.c_str(), &hints, &res);
        if (rc != 0 || res == nullptr) {
            job->error = std::string("DNS 解析失败: ") + gai_strerror(rc);
            return;
        }
        TcpAttemptResult r = probeTcpAddrList(res, clampedTimeout, false);
        freeaddrinfo(res);
        job->usedProtocol = "TCP";
        job->resolvedIp = r.resolvedIp;
        job->usedPort = job->port;
        job->latencyMs = r.latencyMs;
        job->ok = r.connected;
        job->reachable = r.connected || r.refused;
        if (!r.connected) {
            job->error = r.lastErr != 0 ? strerror(r.lastErr) : "Timeout";
        }
        return;
    }

    // Standard ping mode: attempt unprivileged ICMP first, then transparently fall back to TCP reachability
    struct addrinfo hints {};
    hints.ai_family = AF_INET;
    hints.ai_socktype = SOCK_DGRAM;
    struct addrinfo* icmpRes = nullptr;
    int irc = getaddrinfo(job->host.c_str(), nullptr, &hints, &icmpRes);
    if (irc == 0 && icmpRes != nullptr) {
        const auto* dst4 = reinterpret_cast<const struct sockaddr_in*>(icmpRes->ai_addr);
        job->resolvedIp = sockaddrToIp(icmpRes->ai_addr);
        bool permDenied = false;
        std::string icmpErr;
        int ttl = 0;
        double rtt = 0.0;
        if (tryIcmpEcho(dst4, clampedTimeout, static_cast<uint16_t>(job->seq), ttl, rtt, permDenied, icmpErr)) {
            freeaddrinfo(icmpRes);
            job->ok = true;
            job->reachable = true;
            job->usedProtocol = "ICMP";
            job->ttl = ttl;
            job->latencyMs = rtt;
            return;
        }
        freeaddrinfo(icmpRes);
        if (!permDenied) {
            job->ok = false;
            job->reachable = false;
            job->usedProtocol = "ICMP";
            job->error = icmpErr;
            return;
        }
    }

    const int fallbackPorts[3] = {443, 80, 22};
    for (int p : fallbackPorts) {
        struct addrinfo tcpHints {};
        tcpHints.ai_family = AF_UNSPEC;
        tcpHints.ai_socktype = SOCK_STREAM;
        std::string pStr = std::to_string(p);
        struct addrinfo* res = nullptr;
        int grc = getaddrinfo(job->host.c_str(), pStr.c_str(), &tcpHints, &res);
        if (grc != 0 || res == nullptr) {
            if (job->error.empty()) {
                job->error = std::string("DNS 解析失败: ") + gai_strerror(grc);
            }
            continue;
        }
        TcpAttemptResult r = probeTcpAddrList(res, std::min(clampedTimeout, 1500), false);
        freeaddrinfo(res);
        if (job->resolvedIp.empty()) {
            job->resolvedIp = r.resolvedIp;
        }
        if (r.connected || r.refused) {
            job->ok = true;
            job->reachable = true;
            job->usedPort = p;
            job->latencyMs = r.latencyMs;
            job->usedProtocol = r.connected
                ? ("TCP:" + std::to_string(p) + " (ICMP受限回退)")
                : ("TCP:" + std::to_string(p) + " RST (ICMP受限回退)");
            return;
        }
        job->error = r.lastErr != 0 ? strerror(r.lastErr) : "Request timeout";
    }
    job->usedProtocol = "TCP:443/80 (ICMP受限回退)";
    job->ok = false;
    job->reachable = false;
}

void completePingWork(napi_env env, napi_status /*status*/, void* data) {
    std::unique_ptr<PingJob> job(static_cast<PingJob*>(data));
    napi_value obj = nullptr;
    napi_create_object(env, &obj);
    setPropBool(env, obj, "ok", job->ok);
    setPropBool(env, obj, "reachable", job->reachable);
    setPropString(env, obj, "usedProtocol", job->usedProtocol);
    setPropString(env, obj, "resolvedIp", job->resolvedIp);
    setPropInt64(env, obj, "port", job->usedPort);
    setPropInt64(env, obj, "ttl", job->ttl);
    setPropDouble(env, obj, "latencyMs", job->latencyMs);
    setPropString(env, obj, "error", job->error);
    napi_resolve_deferred(env, job->deferred, obj);
    napi_delete_async_work(env, job->work);
}

struct ScanEntry {
    int port = 0;
    std::string status;
    double latencyMs = 0.0;
    std::string banner;
};

struct ScanJob {
    napi_async_work work = nullptr;
    napi_deferred deferred = nullptr;
    std::string host;
    std::vector<int> ports;
    int timeoutMs = 1500;
    bool ok = false;
    std::string resolvedIp;
    std::string error;
    std::vector<ScanEntry> results;
};

void scanPortBatch(
    const struct addrinfo* addrTemplate,
    const std::vector<int>& batchPorts,
    int timeoutMs,
    std::vector<ScanEntry>& outResults
) {
    struct PendingSock {
        int port = 0;
        int fd = -1;
        bool done = false;
        std::string status = "timeout";
        double latencyMs = 0.0;
        std::string banner;
    };

    std::vector<PendingSock> socks;
    socks.reserve(batchPorts.size());
    auto batchStart = std::chrono::steady_clock::now();

    for (int port : batchPorts) {
        PendingSock item;
        item.port = port;

        struct sockaddr_storage ss {};
        std::memcpy(&ss, addrTemplate->ai_addr, addrTemplate->ai_addrlen);
        if (ss.ss_family == AF_INET) {
            reinterpret_cast<struct sockaddr_in*>(&ss)->sin_port = htons(static_cast<uint16_t>(port));
        } else if (ss.ss_family == AF_INET6) {
            reinterpret_cast<struct sockaddr_in6*>(&ss)->sin6_port = htons(static_cast<uint16_t>(port));
        }

        int fd = socket(addrTemplate->ai_family, SOCK_STREAM, addrTemplate->ai_protocol);
        if (fd < 0) {
            item.done = true;
            item.status = "error";
            socks.push_back(item);
            continue;
        }
        int flags = fcntl(fd, F_GETFL, 0);
        if (flags >= 0) {
            fcntl(fd, F_SETFL, flags | O_NONBLOCK);
        }
        int rc = connect(fd, reinterpret_cast<const struct sockaddr*>(&ss), addrTemplate->ai_addrlen);
        if (rc == 0) {
            item.done = true;
            item.status = "open";
            item.latencyMs = elapsedMsDouble(batchStart);
        } else if (errno != EINPROGRESS) {
            item.done = true;
            item.status = (errno == ECONNREFUSED) ? "closed" : "error";
            item.latencyMs = elapsedMsDouble(batchStart);
            close(fd);
            fd = -1;
        }
        item.fd = fd;
        socks.push_back(item);
    }

    auto deadline = batchStart + std::chrono::milliseconds(timeoutMs);
    while (true) {
        std::vector<struct pollfd> pfds;
        std::vector<size_t> mapIdx;
        for (size_t i = 0; i < socks.size(); ++i) {
            if (!socks[i].done && socks[i].fd >= 0) {
                struct pollfd pfd {};
                pfd.fd = socks[i].fd;
                pfd.events = POLLOUT;
                pfds.push_back(pfd);
                mapIdx.push_back(i);
            }
        }
        if (pfds.empty()) {
            break;
        }
        auto now = std::chrono::steady_clock::now();
        if (now >= deadline) {
            break;
        }
        int remain = static_cast<int>(
            std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count()
        );
        int pr = poll(pfds.data(), pfds.size(), std::max(1, remain));
        if (pr < 0) {
            if (errno == EINTR) {
                continue;
            }
            break;
        }
        if (pr == 0) {
            break;
        }
        double nowMs = elapsedMsDouble(batchStart);
        for (size_t k = 0; k < pfds.size(); ++k) {
            if ((pfds[k].revents & (POLLOUT | POLLERR | POLLHUP)) == 0) {
                continue;
            }
            PendingSock& item = socks[mapIdx[k]];
            int soErr = 0;
            socklen_t len = sizeof(soErr);
            if (getsockopt(item.fd, SOL_SOCKET, SO_ERROR, &soErr, &len) == 0 && soErr == 0) {
                item.status = "open";
            } else {
                item.status = (soErr == ECONNREFUSED) ? "closed" : "timeout";
            }
            item.latencyMs = nowMs;
            item.done = true;
        }
    }

    for (auto& item : socks) {
        if (item.fd >= 0) {
            if (item.status == "open") {
                struct pollfd rpfd {};
                rpfd.fd = item.fd;
                rpfd.events = POLLIN;
                if (poll(&rpfd, 1, 150) > 0 && (rpfd.revents & POLLIN) != 0) {
                    char buf[128] = {0};
                    ssize_t n = recv(item.fd, buf, sizeof(buf) - 1, 0);
                    if (n > 0) {
                        for (ssize_t i = 0; i < n; ++i) {
                            unsigned char ch = static_cast<unsigned char>(buf[i]);
                            if (ch >= 32 && ch <= 126) {
                                item.banner.push_back(static_cast<char>(ch));
                            } else if (ch == '\r' || ch == '\n') {
                                break;
                            }
                        }
                    }
                }
            }
            close(item.fd);
        }
        if (!item.done) {
            item.status = "timeout";
            item.latencyMs = timeoutMs;
        }
        ScanEntry entry;
        entry.port = item.port;
        entry.status = item.status;
        entry.latencyMs = item.latencyMs;
        entry.banner = item.banner;
        outResults.push_back(entry);
    }
}

void executeScanWork(napi_env /*env*/, void* data) {
    auto* job = static_cast<ScanJob*>(data);
    int clampedTimeout = std::max(250, std::min(5000, job->timeoutMs));

    struct addrinfo hints {};
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;
    struct addrinfo* res = nullptr;
    int rc = getaddrinfo(job->host.c_str(), nullptr, &hints, &res);
    if (rc != 0 || res == nullptr) {
        job->ok = false;
        job->error = std::string("DNS 解析失败: ") + gai_strerror(rc);
        return;
    }

    const struct addrinfo* targetAddr = pickPreferredScanAddr(res);
    job->resolvedIp = sockaddrToIp(targetAddr->ai_addr);
    const size_t kBatchSize = 24;
    for (size_t offset = 0; offset < job->ports.size(); offset += kBatchSize) {
        size_t end = std::min(job->ports.size(), offset + kBatchSize);
        std::vector<int> batch(job->ports.begin() + static_cast<ptrdiff_t>(offset),
                               job->ports.begin() + static_cast<ptrdiff_t>(end));
        scanPortBatch(targetAddr, batch, clampedTimeout, job->results);
    }
    freeaddrinfo(res);
    job->ok = true;
}

void completeScanWork(napi_env env, napi_status /*status*/, void* data) {
    std::unique_ptr<ScanJob> job(static_cast<ScanJob*>(data));
    napi_value obj = nullptr;
    napi_create_object(env, &obj);
    setPropBool(env, obj, "ok", job->ok);
    setPropString(env, obj, "host", job->host);
    setPropString(env, obj, "resolvedIp", job->resolvedIp);
    setPropString(env, obj, "error", job->error);

    napi_value arr = nullptr;
    napi_create_array_with_length(env, job->results.size(), &arr);
    for (size_t i = 0; i < job->results.size(); ++i) {
        napi_value item = nullptr;
        napi_create_object(env, &item);
        setPropInt64(env, item, "port", job->results[i].port);
        setPropString(env, item, "status", job->results[i].status);
        setPropDouble(env, item, "latencyMs", job->results[i].latencyMs);
        setPropString(env, item, "banner", job->results[i].banner);
        napi_set_element(env, arr, static_cast<uint32_t>(i), item);
    }
    napi_set_named_property(env, obj, "results", arr);
    napi_resolve_deferred(env, job->deferred, obj);
    napi_delete_async_work(env, job->work);
}

std::string bioToString(BIO* bio) {
    BUF_MEM* bptr = nullptr;
    BIO_get_mem_ptr(bio, &bptr);
    if (bptr == nullptr || bptr->data == nullptr || bptr->length == 0) {
        return "";
    }
    return std::string(bptr->data, bptr->length);
}

std::string x509NameToString(X509_NAME* name) {
    if (name == nullptr) {
        return "";
    }
    BIO* bio = BIO_new(BIO_s_mem());
    if (bio == nullptr) {
        return "";
    }
    X509_NAME_print_ex(bio, name, 0, XN_FLAG_RFC2253 & ~ASN1_STRFLGS_ESC_MSB);
    std::string out = bioToString(bio);
    BIO_free(bio);
    return out;
}

std::string asn1TimeToString(const ASN1_TIME* tmVal) {
    if (tmVal == nullptr) {
        return "";
    }
    BIO* bio = BIO_new(BIO_s_mem());
    if (bio == nullptr) {
        return "";
    }
    ASN1_TIME_print(bio, tmVal);
    std::string out = bioToString(bio);
    BIO_free(bio);
    return out;
}

std::string bytesToColonHex(const unsigned char* bytes, size_t len) {
    static const char kHex[] = "0123456789ABCDEF";
    std::string out;
    out.reserve(len * 3);
    for (size_t i = 0; i < len; ++i) {
        if (i > 0) {
            out.push_back(':');
        }
        out.push_back(kHex[(bytes[i] >> 4) & 0x0F]);
        out.push_back(kHex[bytes[i] & 0x0F]);
    }
    return out;
}

} // namespace

napi_value NapiLocalSysInfo(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    std::string filesDir = argc >= 1 ? getNapiStringArg(env, args[0]) : "";

    napi_value obj = nullptr;
    napi_create_object(env, &obj);

    struct utsname u {};
    bool unameOk = (uname(&u) == 0);
    setPropBool(env, obj, "ok", unameOk);
    setPropString(env, obj, "sysname", unameOk ? u.sysname : "");
    setPropString(env, obj, "nodename", unameOk ? u.nodename : "");
    setPropString(env, obj, "release", unameOk ? u.release : "");
    setPropString(env, obj, "version", unameOk ? u.version : "");
    setPropString(env, obj, "machine", unameOk ? u.machine : "");
    setPropInt64(env, obj, "uid", static_cast<int64_t>(getuid()));

    int64_t totalBytes = 0;
    int64_t freeBytes = 0;
    if (!filesDir.empty()) {
        struct statvfs st {};
        if (statvfs(filesDir.c_str(), &st) == 0) {
            uint64_t blockSize = st.f_frsize > 0 ? st.f_frsize : st.f_bsize;
            totalBytes = static_cast<int64_t>(static_cast<uint64_t>(st.f_blocks) * blockSize);
            freeBytes = static_cast<int64_t>(static_cast<uint64_t>(st.f_bavail) * blockSize);
        }
    }
    setPropInt64(env, obj, "fsTotalBytes", totalBytes);
    setPropInt64(env, obj, "fsFreeBytes", freeBytes);
    return obj;
}

napi_value NapiLocalNetworkInterfaces(napi_env env, napi_callback_info /*info*/) {
    napi_value arr = nullptr;
    napi_create_array(env, &arr);

    struct ifaddrs* ifa = nullptr;
    if (getifaddrs(&ifa) != 0 || ifa == nullptr) {
        return arr;
    }

    uint32_t idx = 0;
    for (struct ifaddrs* p = ifa; p != nullptr; p = p->ifa_next) {
        if (p->ifa_addr == nullptr) {
            continue;
        }
        int fam = p->ifa_addr->sa_family;
        if (fam != AF_INET && fam != AF_INET6) {
            continue;
        }
        std::string addrStr = sockaddrToIp(p->ifa_addr);
        if (addrStr.empty()) {
            continue;
        }
        std::string maskStr = sockaddrToIp(p->ifa_netmask);

        napi_value item = nullptr;
        napi_create_object(env, &item);
        setPropString(env, item, "name", p->ifa_name != nullptr ? p->ifa_name : "");
        setPropString(env, item, "family", fam == AF_INET6 ? "IPv6" : "IPv4");
        setPropString(env, item, "address", addrStr);
        setPropString(env, item, "netmask", maskStr);
        setPropBool(env, item, "up", (p->ifa_flags & IFF_UP) != 0);
        setPropBool(env, item, "running", (p->ifa_flags & IFF_RUNNING) != 0);
        setPropBool(env, item, "loopback", (p->ifa_flags & IFF_LOOPBACK) != 0);
        napi_set_element(env, arr, idx++, item);
    }

    freeifaddrs(ifa);
    return arr;
}

napi_value NapiLocalDnsResolve(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    napi_create_promise(env, &deferred, &promise);

    std::string host = argc >= 1 ? getNapiStringArg(env, args[0]) : "";
    std::string family = argc >= 2 ? getNapiStringArg(env, args[1]) : "all";

    auto* job = new DnsJob();
    job->deferred = deferred;
    job->host = host;
    job->familyFilter = family;

    napi_value resName = nullptr;
    napi_create_string_utf8(env, "OpsPocketLocalDns", NAPI_AUTO_LENGTH, &resName);
    if (host.empty() ||
        napi_create_async_work(env, nullptr, resName, executeDnsWork, completeDnsWork, job, &job->work) != napi_ok ||
        napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->work != nullptr) {
            napi_delete_async_work(env, job->work);
        }
        delete job;
        napi_value obj = nullptr;
        napi_create_object(env, &obj);
        setPropBool(env, obj, "ok", false);
        setPropString(env, obj, "host", host);
        setPropString(env, obj, "error", "主机名为空或无法调度 DNS 查询");
        napi_resolve_deferred(env, deferred, obj);
    }
    return promise;
}

napi_value NapiLocalPingOnce(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    napi_create_promise(env, &deferred, &promise);

    std::string host = argc >= 1 ? getNapiStringArg(env, args[0]) : "";
    int64_t port = 0;
    int64_t timeoutMs = 2000;
    int64_t seq = 1;
    if (argc >= 2 && args[1] != nullptr) {
        napi_get_value_int64(env, args[1], &port);
    }
    if (argc >= 3 && args[2] != nullptr) {
        napi_get_value_int64(env, args[2], &timeoutMs);
    }
    if (argc >= 4 && args[3] != nullptr) {
        napi_get_value_int64(env, args[3], &seq);
    }

    auto* job = new PingJob();
    job->deferred = deferred;
    job->host = host;
    job->port = static_cast<int>(port);
    job->timeoutMs = static_cast<int>(timeoutMs);
    job->seq = static_cast<int>(seq);

    napi_value resName = nullptr;
    napi_create_string_utf8(env, "OpsPocketLocalPing", NAPI_AUTO_LENGTH, &resName);
    if (host.empty() ||
        napi_create_async_work(env, nullptr, resName, executePingWork, completePingWork, job, &job->work) != napi_ok ||
        napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->work != nullptr) {
            napi_delete_async_work(env, job->work);
        }
        delete job;
        napi_value obj = nullptr;
        napi_create_object(env, &obj);
        setPropBool(env, obj, "ok", false);
        setPropBool(env, obj, "reachable", false);
        setPropString(env, obj, "error", "目标主机不能为空");
        napi_resolve_deferred(env, deferred, obj);
    }
    return promise;
}

napi_value NapiLocalScanPorts(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    napi_create_promise(env, &deferred, &promise);

    std::string host = argc >= 1 ? getNapiStringArg(env, args[0]) : "";
    std::vector<int> ports;
    if (argc >= 2 && args[1] != nullptr) {
        bool isArr = false;
        if (napi_is_array(env, args[1], &isArr) == napi_ok && isArr) {
            uint32_t arrLen = 0;
            napi_get_array_length(env, args[1], &arrLen);
            uint32_t capped = std::min<uint32_t>(arrLen, 256);
            for (uint32_t i = 0; i < capped; ++i) {
                napi_value elem = nullptr;
                int64_t pVal = 0;
                if (napi_get_element(env, args[1], i, &elem) == napi_ok &&
                    napi_get_value_int64(env, elem, &pVal) == napi_ok &&
                    pVal >= 1 && pVal <= 65535) {
                    ports.push_back(static_cast<int>(pVal));
                }
            }
        }
    }
    int64_t timeoutMs = 1500;
    if (argc >= 3 && args[2] != nullptr) {
        napi_get_value_int64(env, args[2], &timeoutMs);
    }

    auto* job = new ScanJob();
    job->deferred = deferred;
    job->host = host;
    job->ports = std::move(ports);
    job->timeoutMs = static_cast<int>(timeoutMs);

    napi_value resName = nullptr;
    napi_create_string_utf8(env, "OpsPocketLocalScan", NAPI_AUTO_LENGTH, &resName);
    if (host.empty() || job->ports.empty() ||
        napi_create_async_work(env, nullptr, resName, executeScanWork, completeScanWork, job, &job->work) != napi_ok ||
        napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->work != nullptr) {
            napi_delete_async_work(env, job->work);
        }
        delete job;
        napi_value obj = nullptr;
        napi_create_object(env, &obj);
        setPropBool(env, obj, "ok", false);
        setPropString(env, obj, "host", host);
        setPropString(env, obj, "error", "主机或端口列表为空");
        napi_resolve_deferred(env, deferred, obj);
    }
    return promise;
}

napi_value NapiLocalInspectX509Cert(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = {nullptr};
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_value obj = nullptr;
    napi_create_object(env, &obj);
    setPropBool(env, obj, "ok", false);

    if (argc < 1 || args[0] == nullptr) {
        setPropString(env, obj, "error", "缺少证书字节数据");
        return obj;
    }

    const unsigned char* rawData = nullptr;
    size_t rawLen = 0;
    bool isTyped = false;
    bool isAb = false;
    if (napi_is_typedarray(env, args[0], &isTyped) == napi_ok && isTyped) {
        napi_typedarray_type ttype;
        napi_value ab = nullptr;
        size_t offset = 0;
        void* ptr = nullptr;
        if (napi_get_typedarray_info(env, args[0], &ttype, &rawLen, &ptr, &ab, &offset) == napi_ok) {
            rawData = static_cast<const unsigned char*>(ptr);
        }
    } else if (napi_is_arraybuffer(env, args[0], &isAb) == napi_ok && isAb) {
        void* ptr = nullptr;
        if (napi_get_arraybuffer_info(env, args[0], &ptr, &rawLen) == napi_ok) {
            rawData = static_cast<const unsigned char*>(ptr);
        }
    }

    if (rawData == nullptr || rawLen == 0) {
        setPropString(env, obj, "error", "证书数据为空");
        return obj;
    }

    bool isPem = false;
    if (argc >= 2 && args[1] != nullptr) {
        napi_get_value_bool(env, args[1], &isPem);
    }

    X509* cert = nullptr;
    if (isPem) {
        BIO* bio = BIO_new_mem_buf(rawData, static_cast<int>(rawLen));
        if (bio != nullptr) {
            cert = PEM_read_bio_X509(bio, nullptr, nullptr, nullptr);
            BIO_free(bio);
        }
    }
    if (cert == nullptr) {
        const unsigned char* p = rawData;
        cert = d2i_X509(nullptr, &p, static_cast<long>(rawLen));
    }
    if (cert == nullptr && !isPem) {
        BIO* bio = BIO_new_mem_buf(rawData, static_cast<int>(rawLen));
        if (bio != nullptr) {
            cert = PEM_read_bio_X509(bio, nullptr, nullptr, nullptr);
            BIO_free(bio);
        }
    }

    if (cert == nullptr) {
        setPropString(env, obj, "error", "OpenSSL 解析 X.509 证书失败");
        return obj;
    }

    setPropBool(env, obj, "ok", true);
    setPropString(env, obj, "error", "");
    setPropString(env, obj, "subject", x509NameToString(X509_get_subject_name(cert)));
    setPropString(env, obj, "issuer", x509NameToString(X509_get_issuer_name(cert)));

    const ASN1_INTEGER* serial = X509_get0_serialNumber(cert);
    std::string serialHex;
    if (serial != nullptr) {
        BIGNUM* bn = ASN1_INTEGER_to_BN(serial, nullptr);
        if (bn != nullptr) {
            char* hex = BN_bn2hex(bn);
            if (hex != nullptr) {
                serialHex = hex;
                OPENSSL_free(hex);
            }
            BN_free(bn);
        }
    }
    setPropString(env, obj, "serialHex", serialHex);

    const ASN1_TIME* nb = X509_get0_notBefore(cert);
    const ASN1_TIME* na = X509_get0_notAfter(cert);
    setPropString(env, obj, "notBefore", asn1TimeToString(nb));
    setPropString(env, obj, "notAfter", asn1TimeToString(na));

    int diffDays = 0;
    int diffSecs = 0;
    bool expired = false;
    if (na != nullptr && ASN1_TIME_diff(&diffDays, &diffSecs, nullptr, na) == 1) {
        expired = (diffDays < 0 || diffSecs < 0);
    }
    setPropInt64(env, obj, "daysRemaining", diffDays);
    setPropBool(env, obj, "isExpired", expired);

    int sigNid = X509_get_signature_nid(cert);
    const char* sigName = sigNid != NID_undef ? OBJ_nid2sn(sigNid) : "unknown";
    setPropString(env, obj, "sigAlg", sigName != nullptr ? sigName : "unknown");

    std::string pubKeyStr = "unknown";
    EVP_PKEY* pkey = X509_get0_pubkey(cert);
    if (pkey != nullptr) {
        int bits = EVP_PKEY_get_bits(pkey);
        int pkId = EVP_PKEY_get_base_id(pkey);
        const char* pkName = OBJ_nid2sn(pkId);
        pubKeyStr = std::string(pkName != nullptr ? pkName : "key") + " (" + std::to_string(bits) + " bits)";
    }
    setPropString(env, obj, "pubKeyInfo", pubKeyStr);

    unsigned char digest[EVP_MAX_MD_SIZE] = {0};
    unsigned int digestLen = 0;
    std::string shaFp;
    if (X509_digest(cert, EVP_sha256(), digest, &digestLen) == 1 && digestLen > 0) {
        shaFp = bytesToColonHex(digest, digestLen);
    }
    setPropString(env, obj, "sha256Fingerprint", shaFp);

    std::vector<std::string> sans;
    auto* sanNames = static_cast<GENERAL_NAMES*>(X509_get_ext_d2i(cert, NID_subject_alt_name, nullptr, nullptr));
    if (sanNames != nullptr) {
        int count = sk_GENERAL_NAME_num(sanNames);
        for (int i = 0; i < count; ++i) {
            const GENERAL_NAME* gn = sk_GENERAL_NAME_value(sanNames, i);
            if (gn == nullptr) {
                continue;
            }
            if (gn->type == GEN_DNS && gn->d.dNSName != nullptr) {
                const unsigned char* s = ASN1_STRING_get0_data(gn->d.dNSName);
                int slen = ASN1_STRING_length(gn->d.dNSName);
                if (s != nullptr && slen > 0) {
                    sans.emplace_back("DNS:" + std::string(reinterpret_cast<const char*>(s), static_cast<size_t>(slen)));
                }
            } else if (gn->type == GEN_IPADD && gn->d.iPAddress != nullptr) {
                const unsigned char* ipBytes = ASN1_STRING_get0_data(gn->d.iPAddress);
                int ipLen = ASN1_STRING_length(gn->d.iPAddress);
                char ipBuf[INET6_ADDRSTRLEN] = {0};
                if (ipLen == 4 && inet_ntop(AF_INET, ipBytes, ipBuf, sizeof(ipBuf)) != nullptr) {
                    sans.emplace_back("IP:" + std::string(ipBuf));
                } else if (ipLen == 16 && inet_ntop(AF_INET6, ipBytes, ipBuf, sizeof(ipBuf)) != nullptr) {
                    sans.emplace_back("IP:" + std::string(ipBuf));
                }
            }
        }
        GENERAL_NAMES_free(sanNames);
    }

    napi_value sanArr = nullptr;
    napi_create_array_with_length(env, sans.size(), &sanArr);
    for (size_t i = 0; i < sans.size(); ++i) {
        napi_value sVal = nullptr;
        napi_create_string_utf8(env, sans[i].c_str(), sans[i].size(), &sVal);
        napi_set_element(env, sanArr, static_cast<uint32_t>(i), sVal);
    }
    napi_set_named_property(env, obj, "sanList", sanArr);

    X509_free(cert);
    return obj;
}

} // namespace opspocket_local
