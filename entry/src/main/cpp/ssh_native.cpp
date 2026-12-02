#include "napi/native_api.h"
#include "hilog/log.h"
#include "local_tools_native.h"

#include <libssh2.h>
#include <libssh2_sftp.h>
#include <openssl/bio.h>
#include <openssl/evp.h>
#include <openssl/pem.h>

#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <netdb.h>
#include <poll.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <unistd.h>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstring>
#include <deque>
#include <fstream>
#include <memory>
#include <mutex>
#include <sstream>
#include <string>
#include <thread>
#include <unordered_map>
#include <vector>

#undef LOG_DOMAIN
#undef LOG_TAG
#define LOG_DOMAIN 0x3210
#define LOG_TAG "OpsPocketSshNative"

namespace {

constexpr size_t kMaxSftpReadBytes = 512 * 1024;
constexpr size_t kMaxExecStdoutBytes = 32 * 1024;
constexpr size_t kMaxExecStderrBytes = 16 * 1024;
constexpr int kMaxSftpDeleteDepth = 32;
constexpr int kConnectTimeoutMs = 8000;

std::once_flag g_libssh2InitFlag;
std::mutex g_knownHostsMutex;

void secureZeroString(std::string& s) {
    if (s.empty()) {
        return;
    }
    volatile char* p = const_cast<volatile char*>(s.data());
    for (size_t i = 0; i < s.size(); ++i) {
        p[i] = 0;
    }
    s.clear();
}

void ensureLibssh2Init() {
    std::call_once(g_libssh2InitFlag, []() {
        libssh2_init(0);
    });
}

struct SshConfig {
    std::string host;
    int port = 22;
    std::string username;
    std::string authType = "password";
    std::string password;
    std::string privateKey;
    std::string knownHostsPath;
    bool strictHostKey = false;

    ~SshConfig() {
        secureZeroString(password);
        secureZeroString(privateKey);
    }
};

struct SshEntry {
    std::string name;
    std::string path;
    bool isDir = false;
    int64_t size = 0;
    std::string permissions;
    double modifiedAt = 0.0;
};

struct ProbeOutcome {
    bool ok = false;
    int64_t latencyMs = 0;
    std::string fingerprint;
    std::string message;
};

struct ExecOutcome {
    bool ok = false;
    int exitCode = -1;
    std::string stdoutText;
    std::string stderrText;
    int64_t durationMs = 0;
    std::string error;
};

static std::string getNapiString(napi_env env, napi_value obj, const char* key, const std::string& defVal = "") {
    if (obj == nullptr) {
        return defVal;
    }
    bool hasProp = false;
    if (napi_has_named_property(env, obj, key, &hasProp) != napi_ok || !hasProp) {
        return defVal;
    }
    napi_value val = nullptr;
    if (napi_get_named_property(env, obj, key, &val) != napi_ok || val == nullptr) {
        return defVal;
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, val, &type) != napi_ok || type != napi_string) {
        return defVal;
    }
    size_t len = 0;
    if (napi_get_value_string_utf8(env, val, nullptr, 0, &len) != napi_ok) {
        return defVal;
    }
    std::string out(len, '\0');
    if (len > 0) {
        size_t copied = 0;
        napi_get_value_string_utf8(env, val, &out[0], len + 1, &copied);
        out.resize(copied);
    }
    return out;
}

static std::string getNapiDirectString(napi_env env, napi_value val) {
    if (val == nullptr) {
        return "";
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, val, &type) != napi_ok || type != napi_string) {
        return "";
    }
    size_t len = 0;
    if (napi_get_value_string_utf8(env, val, nullptr, 0, &len) != napi_ok) {
        return "";
    }
    std::string out(len, '\0');
    if (len > 0) {
        size_t copied = 0;
        napi_get_value_string_utf8(env, val, &out[0], len + 1, &copied);
        out.resize(copied);
    }
    return out;
}

static int64_t getNapiInt64(napi_env env, napi_value obj, const char* key, int64_t defVal = 0) {
    if (obj == nullptr) {
        return defVal;
    }
    bool hasProp = false;
    if (napi_has_named_property(env, obj, key, &hasProp) != napi_ok || !hasProp) {
        return defVal;
    }
    napi_value val = nullptr;
    if (napi_get_named_property(env, obj, key, &val) != napi_ok || val == nullptr) {
        return defVal;
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, val, &type) != napi_ok || type != napi_number) {
        return defVal;
    }
    int64_t out = defVal;
    napi_get_value_int64(env, val, &out);
    return out;
}

static bool getNapiBool(napi_env env, napi_value obj, const char* key, bool defVal = false) {
    if (obj == nullptr) {
        return defVal;
    }
    bool hasProp = false;
    if (napi_has_named_property(env, obj, key, &hasProp) != napi_ok || !hasProp) {
        return defVal;
    }
    napi_value val = nullptr;
    if (napi_get_named_property(env, obj, key, &val) != napi_ok || val == nullptr) {
        return defVal;
    }
    napi_valuetype type = napi_undefined;
    if (napi_typeof(env, val, &type) != napi_ok || type != napi_boolean) {
        return defVal;
    }
    bool out = defVal;
    napi_get_value_bool(env, val, &out);
    return out;
}

static bool parseSshConfig(napi_env env, napi_value cfgObj, SshConfig& out) {
    napi_valuetype type = napi_undefined;
    if (cfgObj == nullptr || napi_typeof(env, cfgObj, &type) != napi_ok || type != napi_object) {
        return false;
    }
    out.host = getNapiString(env, cfgObj, "host");
    out.port = static_cast<int>(getNapiInt64(env, cfgObj, "port", 22));
    if (out.port <= 0 || out.port > 65535) {
        out.port = 22;
    }
    out.username = getNapiString(env, cfgObj, "username");
    out.authType = getNapiString(env, cfgObj, "authType", "password");
    out.password = getNapiString(env, cfgObj, "password");
    out.privateKey = getNapiString(env, cfgObj, "privateKey");
    out.knownHostsPath = getNapiString(env, cfgObj, "knownHostsPath");
    out.strictHostKey = getNapiBool(env, cfgObj, "strictHostKey", false);
    return !out.host.empty() && !out.username.empty();
}

static std::string trimLine(const std::string& raw) {
    size_t start = raw.find_first_not_of(" \t\r\n");
    if (start == std::string::npos) {
        return "";
    }
    size_t end = raw.find_last_not_of(" \t\r\n");
    return raw.substr(start, end - start + 1);
}

static std::string normalizePrivateKeyPem(const std::string& raw) {
    std::string trimmed = trimLine(raw);
    if (trimmed.empty()) {
        return "";
    }
    std::string out;
    out.reserve(trimmed.size() + 2);
    for (size_t i = 0; i < trimmed.size(); ++i) {
        char c = trimmed[i];
        if (c == '\r') {
            if (i + 1 < trimmed.size() && trimmed[i + 1] == '\n') {
                ++i;
            }
            out.push_back('\n');
        } else {
            out.push_back(c);
        }
    }
    if (!out.empty() && out.back() != '\n') {
        out.push_back('\n');
    }
    return out;
}

static std::string stripTrailingSlashes(const std::string& p) {
    if (p.empty()) {
        return "/";
    }
    size_t end = p.size();
    while (end > 1 && p[end - 1] == '/') {
        --end;
    }
    return p.substr(0, end);
}

static bool isBinaryContent(const std::string& data) {
    if (data.empty()) {
        return false;
    }
    size_t sampleLen = std::min<size_t>(data.size(), 8192);
    size_t suspectCount = 0;
    for (size_t i = 0; i < sampleLen; ++i) {
        unsigned char ch = static_cast<unsigned char>(data[i]);
        if (ch == 0x00) {
            return true;
        }
        if ((ch < 0x09) || (ch >= 0x0E && ch <= 0x1F && ch != 0x1B)) {
            ++suspectCount;
        }
    }
    return (suspectCount * 10) > sampleLen;
}

static bool parseOctalModeStrict(const std::string& raw, unsigned long& outMode) {
    std::string cleaned = trimLine(raw);
    if (cleaned.size() < 3 || cleaned.size() > 4) {
        return false;
    }
    for (char c : cleaned) {
        if (c < '0' || c > '7') {
            return false;
        }
    }
    char* endPtr = nullptr;
    long val = strtol(cleaned.c_str(), &endPtr, 8);
    if (endPtr == cleaned.c_str() || *endPtr != '\0' || val < 0 || val > 07777L) {
        return false;
    }
    outMode = static_cast<unsigned long>(val);
    return true;
}

static std::string sanitizeHostKeyField(const std::string& val) {
    std::string cleaned;
    cleaned.reserve(val.size());
    for (char c : val) {
        if (c != '\r' && c != '\n' && c != ' ' && c != '\t') {
            cleaned.push_back(c);
        }
    }
    return cleaned;
}

static std::string formatKnownHostTarget(const std::string& host, int port) {
    return "[" + sanitizeHostKeyField(host) + "]:" + std::to_string(port);
}

static std::string hostKeyTypeName(int keyType) {
    switch (keyType) {
        case LIBSSH2_HOSTKEY_TYPE_RSA:
            return "ssh-rsa";
        case LIBSSH2_HOSTKEY_TYPE_DSS:
            return "ssh-dss";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_256:
            return "ecdsa-sha2-nistp256";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_384:
            return "ecdsa-sha2-nistp384";
        case LIBSSH2_HOSTKEY_TYPE_ECDSA_521:
            return "ecdsa-sha2-nistp521";
        case LIBSSH2_HOSTKEY_TYPE_ED25519:
            return "ssh-ed25519";
        default:
            return "ssh-unknown";
    }
}

static std::string computeSha256Fingerprint(const char* keyBytes, size_t keyLen) {
    unsigned char digest[EVP_MAX_MD_SIZE] = {0};
    unsigned int digestLen = 0;
    if (EVP_Digest(keyBytes, keyLen, digest, &digestLen, EVP_sha256(), nullptr) != 1 || digestLen == 0) {
        return "";
    }
    unsigned char b64[128] = {0};
    int olen = EVP_EncodeBlock(b64, digest, static_cast<int>(digestLen));
    if (olen <= 0) {
        return "";
    }
    std::string fp(reinterpret_cast<const char*>(b64), static_cast<size_t>(olen));
    while (!fp.empty() && fp.back() == '=') {
        fp.pop_back();
    }
    return "SHA256:" + fp;
}

static bool verifyOrStoreHostKey(
    const SshConfig& cfg,
    LIBSSH2_SESSION* session,
    std::string& outFingerprint,
    bool& outNewlyRecorded,
    std::string& outError
) {
    outNewlyRecorded = false;
    size_t keyLen = 0;
    int keyType = LIBSSH2_HOSTKEY_TYPE_UNKNOWN;
    const char* keyBytes = libssh2_session_hostkey(session, &keyLen, &keyType);
    if (keyBytes == nullptr || keyLen == 0) {
        outError = "无法获取远程主机公钥指纹";
        return false;
    }

    std::string typeName = hostKeyTypeName(keyType);
    outFingerprint = computeSha256Fingerprint(keyBytes, keyLen);
    if (outFingerprint.empty()) {
        outError = "计算主机公钥 SHA-256 指纹失败";
        return false;
    }

    if (cfg.knownHostsPath.empty()) {
        return true;
    }

    std::string targetKey = formatKnownHostTarget(cfg.host, cfg.port);
    std::string entryKey = targetKey + " " + typeName;

    std::lock_guard<std::mutex> lock(g_knownHostsMutex);
    std::ifstream in(cfg.knownHostsPath);
    bool foundSameKey = false;
    bool foundMismatch = false;
    std::string expectedFp;
    std::string line;
    while (std::getline(in, line)) {
        std::string clean = trimLine(line);
        if (clean.empty() || clean[0] == '#') {
            continue;
        }
        std::istringstream iss(clean);
        std::string fTarget, fType, fFp;
        if (!(iss >> fTarget >> fType >> fFp)) {
            continue;
        }
        if (fTarget == targetKey && fType == typeName) {
            if (fFp == outFingerprint) {
                foundSameKey = true;
                break;
            }
            foundMismatch = true;
            expectedFp = fFp;
            break;
        }
    }
    in.close();

    if (foundSameKey) {
        return true;
    }
    if (foundMismatch) {
        outError = "SSH 主机密钥指纹变更（" + targetKey + " " + typeName + "）！预期 " +
                   expectedFp + "，实际 " + outFingerprint +
                   "；若确认服务器已重装，请在「SSH 安全与连接设置」或主机编辑页清理旧指纹后重试。";
        return false;
    }
    if (cfg.strictHostKey) {
        outError = "严格主机校验已启用，且未知主机 " + targetKey + " (" + outFingerprint + ")";
        return false;
    }

    std::ofstream out(cfg.knownHostsPath, std::ios::app);
    if (out.is_open()) {
        out << entryKey << " " << outFingerprint << "\n";
        out.flush();
        outNewlyRecorded = true;
    }
    return true;
}

static bool removeKnownHostEntry(const std::string& path, const std::string& host, int port) {
    if (path.empty()) {
        return false;
    }
    std::string targetKey = formatKnownHostTarget(host, port);
    std::lock_guard<std::mutex> lock(g_knownHostsMutex);
    std::ifstream in(path);
    if (!in.is_open()) {
        return true;
    }
    std::vector<std::string> kept;
    std::string line;
    bool removed = false;
    while (std::getline(in, line)) {
        std::string clean = trimLine(line);
        if (!clean.empty() && clean[0] != '#') {
            std::istringstream iss(clean);
            std::string fTarget;
            if (iss >> fTarget && fTarget == targetKey) {
                removed = true;
                continue;
            }
        }
        kept.push_back(line);
    }
    in.close();

    if (!removed) {
        return false;
    }
    std::ofstream out(path, std::ios::trunc);
    if (!out.is_open()) {
        return false;
    }
    for (const std::string& l : kept) {
        out << l << "\n";
    }
    return true;
}

static std::string describeSshSessionError(LIBSSH2_SESSION* session, const std::string& prefix) {
    if (session == nullptr) {
        return prefix;
    }
    char* errmsg = nullptr;
    int errlen = 0;
    int errcode = libssh2_session_last_error(session, &errmsg, &errlen, 0);
    std::string detail = (errmsg != nullptr && errlen > 0) ? std::string(errmsg, static_cast<size_t>(errlen)) : "";
    if (detail.empty()) {
        return prefix + " (err=" + std::to_string(errcode) + ")";
    }
    return prefix + ": " + detail;
}

static void kbdIntPasswordCallback(
    const char* name,
    int nameLen,
    const char* instruction,
    int instructionLen,
    int numPrompts,
    const LIBSSH2_USERAUTH_KBDINT_PROMPT* prompts,
    LIBSSH2_USERAUTH_KBDINT_RESPONSE* responses,
    void** abstract
) {
    (void)name;
    (void)nameLen;
    (void)instruction;
    (void)instructionLen;
    (void)prompts;
    if (abstract == nullptr || *abstract == nullptr || numPrompts <= 0) {
        return;
    }
    const std::string* pwd = static_cast<const std::string*>(*abstract);
    for (int i = 0; i < numPrompts; ++i) {
        char* copy = static_cast<char*>(malloc(pwd->size() + 1));
        if (copy != nullptr) {
            memcpy(copy, pwd->data(), pwd->size());
            copy[pwd->size()] = '\0';
            responses[i].text = copy;
            responses[i].length = static_cast<unsigned int>(pwd->size());
        } else {
            responses[i].text = nullptr;
            responses[i].length = 0;
        }
    }
}

static int connectTcpSocket(
    const std::string& host,
    int port,
    int wakeupReadFd,
    const std::atomic<bool>* stopFlag,
    int& outSockFd,
    std::string& outError
) {
    outSockFd = -1;
    struct addrinfo hints {};
    hints.ai_family = AF_UNSPEC;
    hints.ai_socktype = SOCK_STREAM;

    std::string portStr = std::to_string(port);
    struct addrinfo* res = nullptr;
    int gaiRc = getaddrinfo(host.c_str(), portStr.c_str(), &hints, &res);
    if (gaiRc != 0 || res == nullptr) {
        outError = "DNS 解析失败 (" + host + "): " + gai_strerror(gaiRc);
        return -1;
    }

    int lastErr = 0;
    for (struct addrinfo* rp = res; rp != nullptr; rp = rp->ai_next) {
        if (stopFlag != nullptr && stopFlag->load()) {
            freeaddrinfo(res);
            outError = "连接已取消";
            return -1;
        }

        int fd = socket(rp->ai_family, rp->ai_socktype, rp->ai_protocol);
        if (fd < 0) {
            lastErr = errno;
            continue;
        }

        int oldFlags = fcntl(fd, F_GETFL, 0);
        if (oldFlags >= 0) {
            fcntl(fd, F_SETFL, oldFlags | O_NONBLOCK);
        }

        int rc = connect(fd, rp->ai_addr, rp->ai_addrlen);
        if (rc == 0) {
            if (oldFlags >= 0) {
                fcntl(fd, F_SETFL, oldFlags);
            }
            struct timeval tv {};
            tv.tv_sec = 12;
            tv.tv_usec = 0;
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
            outSockFd = fd;
            freeaddrinfo(res);
            return 0;
        }

        if (errno != EINPROGRESS) {
            lastErr = errno;
            close(fd);
            continue;
        }

        auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(kConnectTimeoutMs);
        bool connected = false;
        while (true) {
            if (stopFlag != nullptr && stopFlag->load()) {
                close(fd);
                freeaddrinfo(res);
                outError = "连接已取消";
                return -1;
            }
            auto now = std::chrono::steady_clock::now();
            if (now >= deadline) {
                lastErr = ETIMEDOUT;
                break;
            }
            int remainMs = static_cast<int>(
                std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count()
            );
            struct pollfd pfds[2] {};
            pfds[0].fd = fd;
            pfds[0].events = POLLOUT;
            nfds_t nfds = 1;
            if (wakeupReadFd >= 0) {
                pfds[1].fd = wakeupReadFd;
                pfds[1].events = POLLIN;
                nfds = 2;
            }
            int pr = poll(pfds, nfds, std::min(remainMs, 250));
            if (pr < 0) {
                if (errno == EINTR) {
                    continue;
                }
                lastErr = errno;
                break;
            }
            if (nfds == 2 && (pfds[1].revents & POLLIN) != 0) {
                char drain[16];
                while (read(wakeupReadFd, drain, sizeof(drain)) > 0) {}
                if (stopFlag != nullptr && stopFlag->load()) {
                    close(fd);
                    freeaddrinfo(res);
                    outError = "连接已取消";
                    return -1;
                }
            }
            if (pr > 0 && (pfds[0].revents & (POLLOUT | POLLERR | POLLHUP)) != 0) {
                int soErr = 0;
                socklen_t len = sizeof(soErr);
                if (getsockopt(fd, SOL_SOCKET, SO_ERROR, &soErr, &len) == 0 && soErr == 0) {
                    connected = true;
                } else {
                    lastErr = (soErr != 0) ? soErr : ECONNREFUSED;
                }
                break;
            }
        }

        if (connected) {
            if (oldFlags >= 0) {
                fcntl(fd, F_SETFL, oldFlags);
            }
            struct timeval tv {};
            tv.tv_sec = 12;
            tv.tv_usec = 0;
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv));
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, sizeof(tv));
            outSockFd = fd;
            freeaddrinfo(res);
            return 0;
        }
        close(fd);
    }

    freeaddrinfo(res);
    outError = "TCP 连接 " + host + ":" + portStr + " 失败: " +
               (lastErr != 0 ? std::string(strerror(lastErr)) : "网络不可达或超时");
    return -1;
}

struct ConnectedSsh {
    int sockFd = -1;
    LIBSSH2_SESSION* session = nullptr;
    std::string fingerprint;
    bool newlyRecordedHostKey = false;
    std::string kbdPwdStorage;

    ~ConnectedSsh() {
        closeAll();
        secureZeroString(kbdPwdStorage);
    }

    void closeAll() {
        if (session != nullptr) {
            libssh2_session_disconnect(session, "OpsPocket client closed");
            libssh2_session_free(session);
            session = nullptr;
        }
        if (sockFd >= 0) {
            close(sockFd);
            sockFd = -1;
        }
    }
};

static bool openAndAuthenticateSsh(
    const SshConfig& cfg,
    int wakeupReadFd,
    const std::atomic<bool>* stopFlag,
    ConnectedSsh& conn,
    std::string& outError
) {
    ensureLibssh2Init();

    if (connectTcpSocket(cfg.host, cfg.port, wakeupReadFd, stopFlag, conn.sockFd, outError) != 0) {
        return false;
    }

    conn.kbdPwdStorage = cfg.password;
    void* kbdAbstract = &conn.kbdPwdStorage;
    conn.session = libssh2_session_init_ex(nullptr, nullptr, nullptr, kbdAbstract);
    if (conn.session == nullptr) {
        outError = "初始化 libssh2 会话失败";
        conn.closeAll();
        return false;
    }

    libssh2_session_set_blocking(conn.session, 1);
    libssh2_session_set_timeout(conn.session, 10000);

    int rc = libssh2_session_handshake(conn.session, conn.sockFd);
    if (rc != 0) {
        outError = describeSshSessionError(conn.session, "SSH 握手失败");
        conn.closeAll();
        return false;
    }

    if (!verifyOrStoreHostKey(cfg, conn.session, conn.fingerprint, conn.newlyRecordedHostKey, outError)) {
        conn.closeAll();
        return false;
    }

    const char* userauthList = libssh2_userauth_list(
        conn.session,
        cfg.username.c_str(),
        static_cast<unsigned int>(cfg.username.size())
    );
    std::string methods = userauthList != nullptr ? std::string(userauthList) : "";

    if (cfg.authType == "key") {
        std::string normalizedKey = normalizePrivateKeyPem(cfg.privateKey);
        if (normalizedKey.empty()) {
            outError = "已选择密钥认证，但私钥内容为空";
            conn.closeAll();
            return false;
        }
        const char* pass = cfg.password.empty() ? nullptr : cfg.password.c_str();
        int authRc = libssh2_userauth_publickey_frommemory(
            conn.session,
            cfg.username.c_str(),
            cfg.username.size(),
            nullptr,
            0,
            normalizedKey.c_str(),
            normalizedKey.size(),
            pass
        );
        bool isOpenSshKey = normalizedKey.find("OPENSSH PRIVATE KEY") != std::string::npos;
        secureZeroString(normalizedKey);
        if (authRc != 0) {
            std::string hint = isOpenSshKey
                ? "（提示：已支持 Ed25519 / RSA / ECDSA 私钥；请核对公钥已写入服务器 authorized_keys 且加密私钥的 Passphrase 正确）"
                : "";
            outError = describeSshSessionError(conn.session, "SSH 私钥认证失败") + hint;
            conn.closeAll();
            return false;
        }
    } else {
        int authRc = -1;
        bool triedPwd = false;
        if (methods.empty() || methods.find("password") != std::string::npos) {
            triedPwd = true;
            authRc = libssh2_userauth_password(conn.session, cfg.username.c_str(), cfg.password.c_str());
        }
        if (authRc != 0 && (methods.find("keyboard-interactive") != std::string::npos || !triedPwd)) {
            authRc = libssh2_userauth_keyboard_interactive(
                conn.session,
                cfg.username.c_str(),
                &kbdIntPasswordCallback
            );
        }
        if (authRc != 0) {
            outError = describeSshSessionError(conn.session, "SSH 密码认证失败（请检查用户名与密码）");
            conn.closeAll();
            return false;
        }
    }

    return true;
}

static std::string formatPosixPermissions(unsigned long mode) {
    char buf[11];
    if (LIBSSH2_SFTP_S_ISDIR(mode)) {
        buf[0] = 'd';
    } else if (LIBSSH2_SFTP_S_ISLNK(mode)) {
        buf[0] = 'l';
    } else {
        buf[0] = '-';
    }
    const unsigned long masks[9] = {
        0400, 0200, 0100,
        0040, 0020, 0010,
        0004, 0002, 0001
    };
    const char chars[9] = { 'r', 'w', 'x', 'r', 'w', 'x', 'r', 'w', 'x' };
    for (int i = 0; i < 9; ++i) {
        buf[i + 1] = (mode & masks[i]) != 0 ? chars[i] : '-';
    }
    buf[10] = '\0';
    return std::string(buf);
}

static size_t utf8SafePrefixLength(const std::string& data) {
    size_t len = data.size();
    if (len == 0) {
        return 0;
    }
    size_t scan = 0;
    while (scan < 3 && scan < len) {
        unsigned char c = static_cast<unsigned char>(data[len - 1 - scan]);
        if ((c & 0x80) == 0) {
            return len;
        }
        if ((c & 0xC0) == 0xC0) {
            size_t expectedLen = 1;
            if ((c & 0xE0) == 0xC0) {
                expectedLen = 2;
            } else if ((c & 0xF0) == 0xE0) {
                expectedLen = 3;
            } else if ((c & 0xF8) == 0xF0) {
                expectedLen = 4;
            }
            size_t available = scan + 1;
            return (available < expectedLen) ? (len - available) : len;
        }
        ++scan;
    }
    return len;
}

/* ==================== Interactive Shell Session Manager ==================== */

struct OutputPayload {
    std::string text;
};

struct StatusPayload {
    bool connected;
    std::string label;
};

struct ErrorPayload {
    std::string message;
};

struct SshSessionContext {
    int64_t id = 0;
    SshConfig config;
    int cols = 80;
    int rows = 24;

    int wakeupFds[2] = { -1, -1 };
    std::atomic<bool> stopRequested { false };

    std::mutex writeMutex;
    std::deque<std::string> outboundChunks;
    bool hasPendingResize = false;
    int pendingCols = 80;
    int pendingRows = 24;

    napi_threadsafe_function tsfnOutput = nullptr;
    napi_threadsafe_function tsfnStatus = nullptr;
    napi_threadsafe_function tsfnError = nullptr;

    ~SshSessionContext() {
        closeWakeupPipes();
    }

    void closeWakeupPipes() {
        for (int i = 0; i < 2; ++i) {
            if (wakeupFds[i] >= 0) {
                close(wakeupFds[i]);
                wakeupFds[i] = -1;
            }
        }
    }

    void notifyWakeup() {
        if (wakeupFds[1] >= 0) {
            char b = 1;
            ssize_t ignored = write(wakeupFds[1], &b, 1);
            (void)ignored;
        }
    }
};

std::mutex g_sessionsMutex;
std::unordered_map<int64_t, std::shared_ptr<SshSessionContext>> g_sessions;
int64_t g_nextSessionId = 1;

static void callTsfnOutput(napi_env env, napi_value jsCb, void* context, void* data) {
    (void)context;
    std::unique_ptr<OutputPayload> payload(static_cast<OutputPayload*>(data));
    if (env == nullptr || jsCb == nullptr || payload == nullptr) {
        return;
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    napi_value strVal = nullptr;
    if (napi_create_string_utf8(env, payload->text.data(), payload->text.size(), &strVal) == napi_ok) {
        napi_value argv[1] = { strVal };
        napi_call_function(env, undefined, jsCb, 1, argv, nullptr);
    }
}

static void callTsfnStatus(napi_env env, napi_value jsCb, void* context, void* data) {
    (void)context;
    std::unique_ptr<StatusPayload> payload(static_cast<StatusPayload*>(data));
    if (env == nullptr || jsCb == nullptr || payload == nullptr) {
        return;
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    napi_value boolVal = nullptr;
    napi_value strVal = nullptr;
    if (napi_get_boolean(env, payload->connected, &boolVal) == napi_ok &&
        napi_create_string_utf8(env, payload->label.data(), payload->label.size(), &strVal) == napi_ok) {
        napi_value argv[2] = { boolVal, strVal };
        napi_call_function(env, undefined, jsCb, 2, argv, nullptr);
    }
}

static void callTsfnError(napi_env env, napi_value jsCb, void* context, void* data) {
    (void)context;
    std::unique_ptr<ErrorPayload> payload(static_cast<ErrorPayload*>(data));
    if (env == nullptr || jsCb == nullptr || payload == nullptr) {
        return;
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    napi_value strVal = nullptr;
    if (napi_create_string_utf8(env, payload->message.data(), payload->message.size(), &strVal) == napi_ok) {
        napi_value argv[1] = { strVal };
        napi_call_function(env, undefined, jsCb, 1, argv, nullptr);
    }
}

static void emitOutput(const std::shared_ptr<SshSessionContext>& ctx, const std::string& text) {
    if (text.empty() || ctx->stopRequested.load() || ctx->tsfnOutput == nullptr) {
        return;
    }
    auto* payload = new OutputPayload{ text };
    if (napi_call_threadsafe_function(ctx->tsfnOutput, payload, napi_tsfn_nonblocking) != napi_ok) {
        delete payload;
    }
}

static void emitStatus(const std::shared_ptr<SshSessionContext>& ctx, bool connected, const std::string& label) {
    if (ctx->tsfnStatus == nullptr) {
        return;
    }
    auto* payload = new StatusPayload{ connected, label };
    if (napi_call_threadsafe_function(ctx->tsfnStatus, payload, napi_tsfn_nonblocking) != napi_ok) {
        delete payload;
    }
}

static void emitError(const std::shared_ptr<SshSessionContext>& ctx, const std::string& msg) {
    if (ctx->stopRequested.load() || ctx->tsfnError == nullptr) {
        return;
    }
    auto* payload = new ErrorPayload{ msg };
    if (napi_call_threadsafe_function(ctx->tsfnError, payload, napi_tsfn_nonblocking) != napi_ok) {
        delete payload;
    }
}

static void releaseSessionTfsns(const std::shared_ptr<SshSessionContext>& ctx) {
    if (ctx->tsfnOutput != nullptr) {
        napi_release_threadsafe_function(ctx->tsfnOutput, napi_tsfn_release);
        ctx->tsfnOutput = nullptr;
    }
    if (ctx->tsfnStatus != nullptr) {
        napi_release_threadsafe_function(ctx->tsfnStatus, napi_tsfn_release);
        ctx->tsfnStatus = nullptr;
    }
    if (ctx->tsfnError != nullptr) {
        napi_release_threadsafe_function(ctx->tsfnError, napi_tsfn_release);
        ctx->tsfnError = nullptr;
    }
}

static void shellWorkerLoop(std::shared_ptr<SshSessionContext> ctx) {
    ConnectedSsh conn;
    std::string err;
    emitStatus(ctx, false, "正在连接 " + ctx->config.host + ":" + std::to_string(ctx->config.port) + "...");

    if (!openAndAuthenticateSsh(ctx->config, ctx->wakeupFds[0], &ctx->stopRequested, conn, err)) {
        if (!ctx->stopRequested.load()) {
            emitError(ctx, err);
            emitStatus(ctx, false, "连接失败");
        }
        releaseSessionTfsns(ctx);
        std::lock_guard<std::mutex> lock(g_sessionsMutex);
        g_sessions.erase(ctx->id);
        return;
    }

    if (conn.newlyRecordedHostKey) {
        emitOutput(ctx, "[SSH 安全] 首次连接已信任并记录主机指纹 (" + conn.fingerprint + ")\r\n");
    }

    LIBSSH2_CHANNEL* channel = libssh2_channel_open_session(conn.session);
    if (channel == nullptr) {
        emitError(ctx, describeSshSessionError(conn.session, "打开 SSH Channel 失败"));
        emitStatus(ctx, false, "会话建立失败");
        releaseSessionTfsns(ctx);
        std::lock_guard<std::mutex> lock(g_sessionsMutex);
        g_sessions.erase(ctx->id);
        return;
    }

    int initCols = ctx->cols > 0 ? ctx->cols : 80;
    int initRows = ctx->rows > 0 ? ctx->rows : 24;
    if (libssh2_channel_request_pty_ex(
            channel, "xterm-256color", 14, nullptr, 0,
            static_cast<unsigned int>(initCols), static_cast<unsigned int>(initRows), 0, 0) != 0) {
        libssh2_channel_free(channel);
        emitError(ctx, describeSshSessionError(conn.session, "申请 PTY 终端失败"));
        emitStatus(ctx, false, "PTY 失败");
        releaseSessionTfsns(ctx);
        std::lock_guard<std::mutex> lock(g_sessionsMutex);
        g_sessions.erase(ctx->id);
        return;
    }

    if (libssh2_channel_shell(channel) != 0) {
        libssh2_channel_free(channel);
        emitError(ctx, describeSshSessionError(conn.session, "启动交互式 Shell 失败"));
        emitStatus(ctx, false, "Shell 启动失败");
        releaseSessionTfsns(ctx);
        std::lock_guard<std::mutex> lock(g_sessionsMutex);
        g_sessions.erase(ctx->id);
        return;
    }

    libssh2_keepalive_config(conn.session, 1, 20);
    libssh2_session_set_blocking(conn.session, 0);
    std::string connectedLabel = "已连接 · " + ctx->config.username + "@" + ctx->config.host;
    if (ctx->config.port != 22 && ctx->config.port > 0) {
        connectedLabel += ":" + std::to_string(ctx->config.port);
    }
    emitStatus(ctx, true, connectedLabel);

    std::string utf8Pending;
    char readBuf[8192];

    while (!ctx->stopRequested.load()) {
        // 1. Apply pending resize if any
        int resizeCols = 0;
        int resizeRows = 0;
        bool doResize = false;
        {
            std::lock_guard<std::mutex> lk(ctx->writeMutex);
            if (ctx->hasPendingResize) {
                resizeCols = ctx->pendingCols;
                resizeRows = ctx->pendingRows;
                ctx->hasPendingResize = false;
                doResize = true;
            }
        }
        if (doResize && resizeCols > 0 && resizeRows > 0) {
            int rrc = libssh2_channel_request_pty_size(channel, resizeCols, resizeRows);
            if (rrc == LIBSSH2_ERROR_EAGAIN) {
                std::lock_guard<std::mutex> lk(ctx->writeMutex);
                if (!ctx->hasPendingResize) {
                    ctx->hasPendingResize = true;
                    ctx->pendingCols = resizeCols;
                    ctx->pendingRows = resizeRows;
                }
            }
        }

        // 2. Drain outbound input chunks
        bool writeBlocked = false;
        while (!ctx->stopRequested.load()) {
            std::string front;
            {
                std::lock_guard<std::mutex> lk(ctx->writeMutex);
                if (ctx->outboundChunks.empty()) {
                    break;
                }
                front = ctx->outboundChunks.front();
            }
            if (front.empty()) {
                std::lock_guard<std::mutex> lk(ctx->writeMutex);
                if (!ctx->outboundChunks.empty()) {
                    ctx->outboundChunks.pop_front();
                }
                continue;
            }
            ssize_t written = libssh2_channel_write(channel, front.data(), front.size());
            if (written > 0) {
                std::lock_guard<std::mutex> lk(ctx->writeMutex);
                if (!ctx->outboundChunks.empty()) {
                    size_t w = static_cast<size_t>(written);
                    if (w >= ctx->outboundChunks.front().size()) {
                        ctx->outboundChunks.pop_front();
                    } else {
                        ctx->outboundChunks.front().erase(0, w);
                    }
                }
            } else if (written == LIBSSH2_ERROR_EAGAIN) {
                writeBlocked = true;
                break;
            } else {
                emitError(ctx, describeSshSessionError(conn.session, "写入远程终端失败"));
                ctx->stopRequested.store(true);
                break;
            }
        }

        // 3. Read available stdout & stderr
        std::string batchOutput;
        bool fatalReadErr = false;
        for (int streamId = 0; streamId <= 1; ++streamId) {
            while (!ctx->stopRequested.load()) {
                ssize_t n = (streamId == 0)
                    ? libssh2_channel_read(channel, readBuf, sizeof(readBuf))
                    : libssh2_channel_read_stderr(channel, readBuf, sizeof(readBuf));
                if (n > 0) {
                    batchOutput.append(readBuf, static_cast<size_t>(n));
                } else if (n == LIBSSH2_ERROR_EAGAIN) {
                    break;
                } else if (n == 0) {
                    break;
                } else {
                    fatalReadErr = true;
                    break;
                }
            }
        }

        if (!batchOutput.empty()) {
            std::string combined = utf8Pending + batchOutput;
            size_t safeLen = utf8SafePrefixLength(combined);
            if (safeLen > 0) {
                emitOutput(ctx, combined.substr(0, safeLen));
            }
            utf8Pending = combined.substr(safeLen);
        }

        if (fatalReadErr || libssh2_channel_eof(channel) != 0) {
            if (!utf8Pending.empty()) {
                emitOutput(ctx, utf8Pending);
                utf8Pending.clear();
            }
            if (!ctx->stopRequested.load()) {
                emitOutput(ctx, "\r\n[SSH] 远端已关闭会话\r\n");
            }
            break;
        }

        int keepaliveNextSec = 5;
        int kaRc = libssh2_keepalive_send(conn.session, &keepaliveNextSec);
        if (kaRc < 0 && kaRc != LIBSSH2_ERROR_EAGAIN) {
            if (!ctx->stopRequested.load()) {
                emitError(ctx, describeSshSessionError(conn.session, "SSH 保活探测失败，连接已中断"));
            }
            break;
        }
        int waitMs = std::max(50, std::min(std::max(1, keepaliveNextSec) * 1000, 5000));

        // 4. Poll socket and wakeup pipe
        int dirs = libssh2_session_block_directions(conn.session);
        struct pollfd pfds[2] {};
        pfds[0].fd = conn.sockFd;
        pfds[0].events = POLLIN;
        if (writeBlocked || (dirs & LIBSSH2_SESSION_BLOCK_OUTBOUND) != 0) {
            pfds[0].events |= POLLOUT;
        }
        pfds[1].fd = ctx->wakeupFds[0];
        pfds[1].events = POLLIN;

        int pr = poll(pfds, 2, waitMs);
        if (pr < 0 && errno != EINTR) {
            break;
        }
        if (pr > 0 && (pfds[1].revents & POLLIN) != 0) {
            char drain[64];
            while (read(ctx->wakeupFds[0], drain, sizeof(drain)) > 0) {}
        }
    }

    libssh2_session_set_timeout(conn.session, 2000);
    libssh2_session_set_blocking(conn.session, 1);
    libssh2_channel_close(channel);
    libssh2_channel_free(channel);
    conn.closeAll();

    if (!ctx->stopRequested.load()) {
        emitStatus(ctx, false, "SSH 已断开");
    }
    releaseSessionTfsns(ctx);
    std::lock_guard<std::mutex> lock(g_sessionsMutex);
    g_sessions.erase(ctx->id);
}

static napi_value createSshEntryObject(napi_env env, const SshEntry& entry) {
    napi_value obj = nullptr;
    napi_create_object(env, &obj);

    napi_value vName = nullptr, vPath = nullptr, vIsDir = nullptr, vSize = nullptr, vPerm = nullptr, vMtime = nullptr;
    napi_create_string_utf8(env, entry.name.c_str(), entry.name.size(), &vName);
    napi_create_string_utf8(env, entry.path.c_str(), entry.path.size(), &vPath);
    napi_get_boolean(env, entry.isDir, &vIsDir);
    napi_create_int64(env, entry.size, &vSize);
    napi_create_string_utf8(env, entry.permissions.c_str(), entry.permissions.size(), &vPerm);
    napi_create_double(env, entry.modifiedAt, &vMtime);

    napi_set_named_property(env, obj, "name", vName);
    napi_set_named_property(env, obj, "path", vPath);
    napi_set_named_property(env, obj, "isDir", vIsDir);
    napi_set_named_property(env, obj, "size", vSize);
    napi_set_named_property(env, obj, "permissions", vPerm);
    napi_set_named_property(env, obj, "modifiedAt", vMtime);
    return obj;
}

static bool deleteSftpRecursive(LIBSSH2_SFTP* sftp, const std::string& targetPath, int depth, std::string& outErr) {
    if (depth > kMaxSftpDeleteDepth) {
        outErr = "目录层级过深，拒绝继续递归删除";
        return false;
    }
    LIBSSH2_SFTP_ATTRIBUTES attrs {};
    if (libssh2_sftp_lstat(sftp, targetPath.c_str(), &attrs) != 0) {
        outErr = "无法访问路径: " + targetPath;
        return false;
    }
    if ((attrs.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) != 0 && LIBSSH2_SFTP_S_ISDIR(attrs.permissions)) {
        LIBSSH2_SFTP_HANDLE* dir = libssh2_sftp_opendir(sftp, targetPath.c_str());
        if (dir == nullptr) {
            outErr = "打开目录失败: " + targetPath;
            return false;
        }
        std::vector<std::string> children;
        char fname[1024];
        LIBSSH2_SFTP_ATTRIBUTES cattrs {};
        while (libssh2_sftp_readdir(dir, fname, sizeof(fname), &cattrs) > 0) {
            std::string name(fname);
            if (name == "." || name == "..") {
                continue;
            }
            std::string child = (targetPath == "/") ? ("/" + name) : (targetPath + "/" + name);
            children.push_back(child);
        }
        libssh2_sftp_closedir(dir);

        for (const std::string& child : children) {
            if (!deleteSftpRecursive(sftp, child, depth + 1, outErr)) {
                return false;
            }
        }
        if (libssh2_sftp_rmdir(sftp, targetPath.c_str()) != 0) {
            outErr = "删除目录失败: " + targetPath;
            return false;
        }
        return true;
    }

    if (libssh2_sftp_unlink(sftp, targetPath.c_str()) != 0) {
        outErr = "删除文件失败: " + targetPath;
        return false;
    }
    return true;
}

/* ==================== NAPI Functions ==================== */

static napi_value NapiOpenShell(napi_env env, napi_callback_info info) {
    size_t argc = 4;
    napi_value args[4] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_value invalidRet = nullptr;
    napi_create_int64(env, -1, &invalidRet);
    if (argc < 4) {
        return invalidRet;
    }

    auto ctx = std::make_shared<SshSessionContext>();
    if (!parseSshConfig(env, args[0], ctx->config)) {
        return invalidRet;
    }

    int64_t cols = 80;
    int64_t rows = 24;
    napi_get_value_int64(env, args[1], &cols);
    napi_get_value_int64(env, args[2], &rows);
    ctx->cols = cols > 0 ? static_cast<int>(cols) : 80;
    ctx->rows = rows > 0 ? static_cast<int>(rows) : 24;

    if (pipe(ctx->wakeupFds) != 0) {
        return invalidRet;
    }
    fcntl(ctx->wakeupFds[0], F_SETFL, O_NONBLOCK);
    fcntl(ctx->wakeupFds[1], F_SETFL, O_NONBLOCK);

    napi_value cbObj = args[3];
    napi_value fnOut = nullptr, fnStatus = nullptr, fnErr = nullptr;
    napi_get_named_property(env, cbObj, "onOutput", &fnOut);
    napi_get_named_property(env, cbObj, "onStatus", &fnStatus);
    napi_get_named_property(env, cbObj, "onError", &fnErr);

    napi_value workName = nullptr;
    napi_create_string_utf8(env, "OpsPocketSshShell", NAPI_AUTO_LENGTH, &workName);
    if (napi_create_threadsafe_function(env, fnOut, nullptr, workName, 0, 1, nullptr, nullptr, nullptr,
            callTsfnOutput, &ctx->tsfnOutput) != napi_ok ||
        napi_create_threadsafe_function(env, fnStatus, nullptr, workName, 0, 1, nullptr, nullptr, nullptr,
            callTsfnStatus, &ctx->tsfnStatus) != napi_ok ||
        napi_create_threadsafe_function(env, fnErr, nullptr, workName, 0, 1, nullptr, nullptr, nullptr,
            callTsfnError, &ctx->tsfnError) != napi_ok) {
        releaseSessionTfsns(ctx);
        return invalidRet;
    }

    int64_t sessionId = 0;
    {
        std::lock_guard<std::mutex> lock(g_sessionsMutex);
        sessionId = g_nextSessionId++;
        ctx->id = sessionId;
        g_sessions[sessionId] = ctx;
    }

    std::thread worker([ctx]() {
        shellWorkerLoop(ctx);
    });
    worker.detach();

    napi_value retVal = nullptr;
    napi_create_int64(env, sessionId, &retVal);
    return retVal;
}

static napi_value NapiWriteShell(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    bool ok = false;
    if (argc >= 2) {
        int64_t sessionId = 0;
        napi_get_value_int64(env, args[0], &sessionId);
        std::string data = getNapiDirectString(env, args[1]);
        std::shared_ptr<SshSessionContext> ctx;
        {
            std::lock_guard<std::mutex> lock(g_sessionsMutex);
            auto it = g_sessions.find(sessionId);
            if (it != g_sessions.end()) {
                ctx = it->second;
            }
        }
        if (ctx != nullptr && !ctx->stopRequested.load()) {
            {
                std::lock_guard<std::mutex> lk(ctx->writeMutex);
                ctx->outboundChunks.push_back(std::move(data));
            }
            ctx->notifyWakeup();
            ok = true;
        }
    }
    napi_value res = nullptr;
    napi_get_boolean(env, ok, &res);
    return res;
}

static napi_value NapiResizeShell(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    bool ok = false;
    if (argc >= 3) {
        int64_t sessionId = 0, cols = 80, rows = 24;
        napi_get_value_int64(env, args[0], &sessionId);
        napi_get_value_int64(env, args[1], &cols);
        napi_get_value_int64(env, args[2], &rows);
        std::shared_ptr<SshSessionContext> ctx;
        {
            std::lock_guard<std::mutex> lock(g_sessionsMutex);
            auto it = g_sessions.find(sessionId);
            if (it != g_sessions.end()) {
                ctx = it->second;
            }
        }
        if (ctx != nullptr && !ctx->stopRequested.load() && cols > 0 && rows > 0) {
            {
                std::lock_guard<std::mutex> lk(ctx->writeMutex);
                ctx->pendingCols = static_cast<int>(cols);
                ctx->pendingRows = static_cast<int>(rows);
                ctx->hasPendingResize = true;
            }
            ctx->notifyWakeup();
            ok = true;
        }
    }
    napi_value res = nullptr;
    napi_get_boolean(env, ok, &res);
    return res;
}

static napi_value NapiCloseShell(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 1) {
        int64_t sessionId = 0;
        napi_get_value_int64(env, args[0], &sessionId);
        std::shared_ptr<SshSessionContext> ctx;
        {
            std::lock_guard<std::mutex> lock(g_sessionsMutex);
            auto it = g_sessions.find(sessionId);
            if (it != g_sessions.end()) {
                ctx = it->second;
                g_sessions.erase(it);
            }
        }
        if (ctx != nullptr) {
            ctx->stopRequested.store(true);
            ctx->notifyWakeup();
        }
    }
    napi_value undef = nullptr;
    napi_get_undefined(env, &undef);
    return undef;
}

struct ProgressPayload {
    int64_t transferred = 0;
    int64_t total = 0;
};

static void callTsfnProgress(napi_env env, napi_value jsCb, void* context, void* data) {
    (void)context;
    std::unique_ptr<ProgressPayload> payload(static_cast<ProgressPayload*>(data));
    if (env == nullptr || jsCb == nullptr || payload == nullptr) {
        return;
    }
    napi_value undefined = nullptr;
    napi_get_undefined(env, &undefined);
    napi_value vTransferred = nullptr;
    napi_value vTotal = nullptr;
    if (napi_create_int64(env, payload->transferred, &vTransferred) == napi_ok &&
        napi_create_int64(env, payload->total, &vTotal) == napi_ok) {
        napi_value argv[2] = { vTransferred, vTotal };
        napi_call_function(env, undefined, jsCb, 2, argv, nullptr);
    }
}

static void emitTransferProgress(napi_threadsafe_function tsfn, int64_t transferred, int64_t total) {
    if (tsfn == nullptr) {
        return;
    }
    auto* payload = new ProgressPayload{ transferred, total };
    if (napi_call_threadsafe_function(tsfn, payload, napi_tsfn_nonblocking) != napi_ok) {
        delete payload;
    }
}

struct SftpSessionContext {
    int64_t id = 0;
    SshConfig config;
    std::mutex opMutex;
    ConnectedSsh conn;
    LIBSSH2_SFTP* sftp = nullptr;
    std::atomic<bool> closed { false };
    std::atomic<bool> cancelTransfer { false };

    ~SftpSessionContext() {
        dropConnectionLocked();
    }

    void dropConnectionLocked() {
        if (sftp != nullptr) {
            if (conn.session != nullptr) {
                libssh2_session_set_timeout(conn.session, 2000);
            }
            libssh2_sftp_shutdown(sftp);
            sftp = nullptr;
        }
        conn.closeAll();
    }

    bool ensureConnectedLocked(std::string& outError) {
        if (closed.load()) {
            outError = "SFTP 会话已关闭";
            return false;
        }
        if (sftp != nullptr && conn.session != nullptr && conn.sockFd >= 0) {
            struct pollfd pfd {};
            pfd.fd = conn.sockFd;
            pfd.events = POLLIN;
            int pr = poll(&pfd, 1, 0);
            if (pr >= 0 && (pfd.revents & (POLLERR | POLLHUP | POLLNVAL)) == 0) {
                return true;
            }
            dropConnectionLocked();
        }
        if (!openAndAuthenticateSsh(config, -1, &closed, conn, outError)) {
            return false;
        }
        sftp = libssh2_sftp_init(conn.session);
        if (sftp == nullptr) {
            outError = describeSshSessionError(conn.session, "初始化 SFTP 子系统失败");
            conn.closeAll();
            return false;
        }
        return true;
    }
};

std::mutex g_sftpSessionsMutex;
std::unordered_map<int64_t, std::shared_ptr<SftpSessionContext>> g_sftpSessions;
int64_t g_nextSftpSessionId = 1;

static bool isSshTransportDropError(LIBSSH2_SESSION* session) {
    if (session == nullptr) {
        return true;
    }
    int err = libssh2_session_last_errno(session);
    return err == LIBSSH2_ERROR_SOCKET_NONE ||
           err == LIBSSH2_ERROR_SOCKET_SEND ||
           err == LIBSSH2_ERROR_SOCKET_RECV ||
           err == LIBSSH2_ERROR_SOCKET_TIMEOUT ||
           err == LIBSSH2_ERROR_SOCKET_DISCONNECT ||
           err == LIBSSH2_ERROR_CHANNEL_CLOSED ||
           err == LIBSSH2_ERROR_CHANNEL_EOF_SENT;
}

enum class SftpOpKind {
    PROBE,
    EXEC_COMMAND,
    LIST_DIR,
    LIST_DIR_RESOLVED,
    READ_FILE,
    WRITE_FILE,
    MKDIR,
    RENAME,
    CHMOD,
    DELETE_PATH,
    DOWNLOAD_TO_FD,
    UPLOAD_FROM_FD
};

struct AsyncOpWork {
    SftpOpKind op = SftpOpKind::PROBE;
    std::shared_ptr<SftpSessionContext> sftpCtx;
    SshConfig config;
    std::string path;
    std::string arg2;
    int localFd = -1;
    int timeoutMs = 10000;
    int64_t expectedTotalBytes = 0;
    int64_t bytesTransferred = 0;
    bool ok = false;
    std::string error;
    std::string textResult;
    ProbeOutcome probeResult;
    ExecOutcome execResult;
    std::vector<SshEntry> entries;
    napi_threadsafe_function tsfnProgress = nullptr;
    napi_deferred deferred = nullptr;
    napi_async_work work = nullptr;
};

static void runSftpOperation(
    ConnectedSsh& conn,
    LIBSSH2_SFTP* sftp,
    AsyncOpWork* job,
    const std::atomic<bool>* cancelFlag,
    const std::atomic<bool>* closedFlag
) {
    auto isCancelled = [cancelFlag, closedFlag]() -> bool {
        return (cancelFlag != nullptr && cancelFlag->load()) ||
               (closedFlag != nullptr && closedFlag->load());
    };

    if (job->op == SftpOpKind::LIST_DIR || job->op == SftpOpKind::LIST_DIR_RESOLVED) {
        std::string dirPath = trimLine(job->path);
        if (dirPath.empty() || dirPath == "~") {
            char resolvedBuf[2048] = {0};
            int rlen = libssh2_sftp_realpath(
                sftp, ".", resolvedBuf, static_cast<unsigned int>(sizeof(resolvedBuf) - 1)
            );
            if (rlen > 0) {
                size_t safeLen = std::min<size_t>(static_cast<size_t>(rlen), sizeof(resolvedBuf) - 1);
                resolvedBuf[safeLen] = '\0';
                dirPath = stripTrailingSlashes(std::string(resolvedBuf, safeLen));
            } else {
                dirPath = "/";
            }
        } else {
            dirPath = stripTrailingSlashes(dirPath);
        }
        job->textResult = dirPath;
        LIBSSH2_SFTP_HANDLE* dir = libssh2_sftp_opendir(sftp, dirPath.c_str());
        if (dir == nullptr) {
            job->ok = false;
            job->error = describeSshSessionError(conn.session, "无法打开目录 " + dirPath);
        } else {
            char fname[1024];
            LIBSSH2_SFTP_ATTRIBUTES attrs {};
            while (libssh2_sftp_readdir(dir, fname, sizeof(fname), &attrs) > 0) {
                std::string name(fname);
                if (name == "." || name == "..") {
                    continue;
                }
                std::string fullPath = (dirPath == "/") ? ("/" + name) : (dirPath + "/" + name);
                unsigned long perms = (attrs.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) != 0 ? attrs.permissions : 0100644;
                bool isDir = LIBSSH2_SFTP_S_ISDIR(perms);
                if (LIBSSH2_SFTP_S_ISLNK(perms)) {
                    LIBSSH2_SFTP_ATTRIBUTES targetAttrs {};
                    if (libssh2_sftp_stat(sftp, fullPath.c_str(), &targetAttrs) == 0 &&
                        (targetAttrs.flags & LIBSSH2_SFTP_ATTR_PERMISSIONS) != 0) {
                        isDir = LIBSSH2_SFTP_S_ISDIR(targetAttrs.permissions);
                    }
                }
                SshEntry entry;
                entry.name = name;
                entry.path = fullPath;
                entry.isDir = isDir;
                entry.size = (attrs.flags & LIBSSH2_SFTP_ATTR_SIZE) != 0 ? static_cast<int64_t>(attrs.filesize) : 0;
                entry.permissions = formatPosixPermissions(perms);
                entry.modifiedAt = (attrs.flags & LIBSSH2_SFTP_ATTR_ACMODTIME) != 0
                    ? static_cast<double>(attrs.mtime) * 1000.0
                    : 0.0;
                job->entries.push_back(std::move(entry));
            }
            libssh2_sftp_closedir(dir);
            std::sort(job->entries.begin(), job->entries.end(), [](const SshEntry& a, const SshEntry& b) {
                if (a.isDir != b.isDir) {
                    return a.isDir && !b.isDir;
                }
                return a.name < b.name;
            });
            job->ok = true;
        }
    } else if (job->op == SftpOpKind::READ_FILE) {
        LIBSSH2_SFTP_ATTRIBUTES attrs {};
        if (libssh2_sftp_stat(sftp, job->path.c_str(), &attrs) == 0 &&
            (attrs.flags & LIBSSH2_SFTP_ATTR_SIZE) != 0 &&
            attrs.filesize > kMaxSftpReadBytes) {
            job->ok = false;
            job->error = "文件超过 512KB 在线编辑上限，请在终端使用 tail/head/grep 查看或直接下载";
        } else {
            LIBSSH2_SFTP_HANDLE* fh = libssh2_sftp_open(sftp, job->path.c_str(), LIBSSH2_FXF_READ, 0);
            if (fh == nullptr) {
                job->ok = false;
                job->error = describeSshSessionError(conn.session, "打开文件失败: " + job->path);
            } else {
                std::string content;
                char buf[8192];
                bool checkedInitial = false;
                while (true) {
                    ssize_t n = libssh2_sftp_read(fh, buf, sizeof(buf));
                    if (n > 0) {
                        if (content.size() + static_cast<size_t>(n) > kMaxSftpReadBytes) {
                            job->ok = false;
                            job->error = "文件超过 512KB 在线读取上限，请使用「下载」导出查看";
                            break;
                        }
                        content.append(buf, static_cast<size_t>(n));
                        if (!checkedInitial && content.size() >= 1024) {
                            checkedInitial = true;
                            if (isBinaryContent(content)) {
                                job->ok = false;
                                job->error = "检测到二进制文件，暂不支持在线文本编辑，请使用「下载」导出查看";
                                break;
                            }
                        }
                    } else if (n == 0) {
                        if (isBinaryContent(content)) {
                            job->ok = false;
                            job->error = "检测到二进制文件，暂不支持在线文本编辑，请使用「下载」导出查看";
                        } else {
                            job->ok = true;
                            job->textResult = std::move(content);
                        }
                        break;
                    } else {
                        job->ok = false;
                        job->error = describeSshSessionError(conn.session, "读取文件失败");
                        break;
                    }
                }
                libssh2_sftp_close(fh);
            }
        }
    } else if (job->op == SftpOpKind::WRITE_FILE) {
        LIBSSH2_SFTP_HANDLE* fh = libssh2_sftp_open(
            sftp,
            job->path.c_str(),
            LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_TRUNC,
            LIBSSH2_SFTP_S_IRUSR | LIBSSH2_SFTP_S_IWUSR | LIBSSH2_SFTP_S_IRGRP | LIBSSH2_SFTP_S_IROTH
        );
        if (fh == nullptr) {
            job->ok = false;
            job->error = describeSshSessionError(conn.session, "打开写入文件失败: " + job->path);
        } else {
            size_t offset = 0;
            bool writeOk = true;
            while (offset < job->arg2.size()) {
                ssize_t n = libssh2_sftp_write(fh, job->arg2.data() + offset, job->arg2.size() - offset);
                if (n <= 0) {
                    writeOk = false;
                    job->error = describeSshSessionError(conn.session, "写入远程文件失败");
                    break;
                }
                offset += static_cast<size_t>(n);
            }
            libssh2_sftp_close(fh);
            job->ok = writeOk;
        }
    } else if (job->op == SftpOpKind::MKDIR) {
        int rc = libssh2_sftp_mkdir(
            sftp,
            job->path.c_str(),
            LIBSSH2_SFTP_S_IRWXU | LIBSSH2_SFTP_S_IRGRP | LIBSSH2_SFTP_S_IXGRP | LIBSSH2_SFTP_S_IROTH | LIBSSH2_SFTP_S_IXOTH
        );
        job->ok = (rc == 0);
        if (!job->ok) {
            job->error = describeSshSessionError(conn.session, "创建目录失败: " + job->path);
        }
    } else if (job->op == SftpOpKind::RENAME) {
        int rc = libssh2_sftp_rename_ex(
            sftp,
            job->path.c_str(),
            static_cast<unsigned int>(job->path.size()),
            job->arg2.c_str(),
            static_cast<unsigned int>(job->arg2.size()),
            LIBSSH2_SFTP_RENAME_OVERWRITE | LIBSSH2_SFTP_RENAME_ATOMIC | LIBSSH2_SFTP_RENAME_NATIVE
        );
        if (rc != 0) {
            rc = libssh2_sftp_rename(sftp, job->path.c_str(), job->arg2.c_str());
        }
        job->ok = (rc == 0);
        if (!job->ok) {
            job->error = describeSshSessionError(conn.session, "重命名/移动失败");
        }
    } else if (job->op == SftpOpKind::CHMOD) {
        unsigned long parsedMode = 0;
        if (!parseOctalModeStrict(job->arg2, parsedMode)) {
            job->ok = false;
            job->error = "无效的八进制权限值: " + job->arg2;
        } else {
            LIBSSH2_SFTP_ATTRIBUTES attrs {};
            attrs.flags = LIBSSH2_SFTP_ATTR_PERMISSIONS;
            attrs.permissions = parsedMode;
            int rc = libssh2_sftp_setstat(sftp, job->path.c_str(), &attrs);
            job->ok = (rc == 0);
            if (!job->ok) {
                job->error = describeSshSessionError(conn.session, "修改权限失败");
            }
        }
    } else if (job->op == SftpOpKind::DELETE_PATH) {
        job->ok = deleteSftpRecursive(sftp, job->path, 0, job->error);
    } else if (job->op == SftpOpKind::DOWNLOAD_TO_FD) {
        if (job->localFd < 0) {
            job->ok = false;
            job->error = "本地目标文件描述符无效";
        } else {
            LIBSSH2_SFTP_HANDLE* fh = libssh2_sftp_open(sftp, job->path.c_str(), LIBSSH2_FXF_READ, 0);
            if (fh == nullptr) {
                job->ok = false;
                job->error = describeSshSessionError(conn.session, "打开远程文件失败: " + job->path);
            } else {
                int64_t totalExpected = job->expectedTotalBytes;
                LIBSSH2_SFTP_ATTRIBUTES fattrs {};
                if (libssh2_sftp_fstat(fh, &fattrs) == 0 && (fattrs.flags & LIBSSH2_SFTP_ATTR_SIZE) != 0) {
                    totalExpected = static_cast<int64_t>(fattrs.filesize);
                }
                emitTransferProgress(job->tsfnProgress, 0, totalExpected);

                char buf[32768];
                bool transferOk = true;
                int64_t total = 0;
                auto lastEmit = std::chrono::steady_clock::now();
                while (true) {
                    if (isCancelled()) {
                        transferOk = false;
                        job->error = "下载已取消";
                        break;
                    }
                    ssize_t n = libssh2_sftp_read(fh, buf, sizeof(buf));
                    if (n > 0) {
                        ssize_t off = 0;
                        while (off < n) {
                            ssize_t w = write(job->localFd, buf + off, static_cast<size_t>(n - off));
                            if (w > 0) {
                                off += w;
                            } else if (w < 0 && errno == EINTR) {
                                continue;
                            } else {
                                transferOk = false;
                                job->error = std::string("写入本地文件失败: ") + strerror(errno);
                                break;
                            }
                        }
                        if (!transferOk) {
                            break;
                        }
                        total += n;
                        auto now = std::chrono::steady_clock::now();
                        if (std::chrono::duration_cast<std::chrono::milliseconds>(now - lastEmit).count() >= 100) {
                            lastEmit = now;
                            emitTransferProgress(job->tsfnProgress, total, totalExpected);
                        }
                    } else if (n == 0) {
                        break;
                    } else {
                        transferOk = false;
                        job->error = describeSshSessionError(conn.session, "读取远程文件失败");
                        break;
                    }
                }
                libssh2_sftp_close(fh);
                if (transferOk) {
                    emitTransferProgress(job->tsfnProgress, total, totalExpected > 0 ? totalExpected : total);
                }
                job->ok = transferOk;
                job->bytesTransferred = total;
            }
        }
    } else if (job->op == SftpOpKind::UPLOAD_FROM_FD) {
        if (job->localFd < 0) {
            job->ok = false;
            job->error = "本地源文件描述符无效";
        } else {
            LIBSSH2_SFTP_HANDLE* fh = libssh2_sftp_open(
                sftp,
                job->path.c_str(),
                LIBSSH2_FXF_WRITE | LIBSSH2_FXF_CREAT | LIBSSH2_FXF_TRUNC,
                LIBSSH2_SFTP_S_IRUSR | LIBSSH2_SFTP_S_IWUSR | LIBSSH2_SFTP_S_IRGRP | LIBSSH2_SFTP_S_IROTH
            );
            if (fh == nullptr) {
                job->ok = false;
                job->error = describeSshSessionError(conn.session, "创建远程文件失败: " + job->path);
            } else {
                int64_t totalExpected = job->expectedTotalBytes;
                emitTransferProgress(job->tsfnProgress, 0, totalExpected);
                char buf[32768];
                bool transferOk = true;
                int64_t total = 0;
                auto lastEmit = std::chrono::steady_clock::now();
                while (true) {
                    if (isCancelled()) {
                        transferOk = false;
                        job->error = "上传已取消";
                        break;
                    }
                    ssize_t n = read(job->localFd, buf, sizeof(buf));
                    if (n > 0) {
                        ssize_t off = 0;
                        while (off < n) {
                            if (isCancelled()) {
                                transferOk = false;
                                job->error = "上传已取消";
                                break;
                            }
                            ssize_t w = libssh2_sftp_write(fh, buf + off, static_cast<size_t>(n - off));
                            if (w <= 0) {
                                transferOk = false;
                                job->error = describeSshSessionError(conn.session, "上传写入远程文件失败");
                                break;
                            }
                            off += w;
                        }
                        if (!transferOk) {
                            break;
                        }
                        total += n;
                        auto now = std::chrono::steady_clock::now();
                        if (std::chrono::duration_cast<std::chrono::milliseconds>(now - lastEmit).count() >= 100) {
                            lastEmit = now;
                            emitTransferProgress(job->tsfnProgress, total, totalExpected);
                        }
                    } else if (n == 0) {
                        break;
                    } else if (errno == EINTR) {
                        continue;
                    } else {
                        transferOk = false;
                        job->error = std::string("读取本地文件失败: ") + strerror(errno);
                        break;
                    }
                }
                libssh2_sftp_close(fh);
                if (transferOk) {
                    emitTransferProgress(job->tsfnProgress, total, totalExpected > 0 ? totalExpected : total);
                }
                job->ok = transferOk;
                job->bytesTransferred = total;
            }
        }
    }
}

static void executeAsyncSshWork(napi_env env, void* data) {
    (void)env;
    auto* job = static_cast<AsyncOpWork*>(data);

    // Persistent SFTP session path (reuses live SSH2/SFTP connection + auto-reconnect once on idle drop)
    if (job->sftpCtx != nullptr) {
        auto ctx = job->sftpCtx;
        std::lock_guard<std::mutex> lk(ctx->opMutex);
        if (job->op == SftpOpKind::DOWNLOAD_TO_FD || job->op == SftpOpKind::UPLOAD_FROM_FD) {
            ctx->cancelTransfer.store(false);
        }
        std::string connErr;
        if (!ctx->ensureConnectedLocked(connErr)) {
            job->ok = false;
            job->error = connErr;
            return;
        }
        runSftpOperation(ctx->conn, ctx->sftp, job, &ctx->cancelTransfer, &ctx->closed);
        bool canRetry = !job->ok && !ctx->closed.load() && !ctx->cancelTransfer.load() &&
                        isSshTransportDropError(ctx->conn.session) &&
                        ((job->op != SftpOpKind::DOWNLOAD_TO_FD && job->op != SftpOpKind::UPLOAD_FROM_FD) ||
                         job->bytesTransferred == 0);
        if (canRetry) {
            ctx->dropConnectionLocked();
            job->entries.clear();
            job->textResult.clear();
            job->error.clear();
            job->bytesTransferred = 0;
            if (ctx->ensureConnectedLocked(connErr)) {
                runSftpOperation(ctx->conn, ctx->sftp, job, &ctx->cancelTransfer, &ctx->closed);
            } else {
                job->ok = false;
                job->error = connErr;
            }
        }
        if (!job->ok && isSshTransportDropError(ctx->conn.session)) {
            ctx->dropConnectionLocked();
        }
        return;
    }

    // Stateless one-shot path (probeSsh & legacy one-shot sftp* calls)
    ConnectedSsh conn;
    auto start = std::chrono::steady_clock::now();
    std::string err;

    if (!openAndAuthenticateSsh(job->config, -1, nullptr, conn, err)) {
        auto rtt = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now() - start).count();
        job->ok = false;
        job->error = err;
        if (job->op == SftpOpKind::PROBE) {
            job->probeResult = { false, rtt, "", err };
        } else if (job->op == SftpOpKind::EXEC_COMMAND) {
            job->execResult = { false, -1, "", "", rtt, err };
        }
        return;
    }

    if (job->op == SftpOpKind::PROBE) {
        auto rtt = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now() - start).count();
        job->ok = true;
        job->probeResult = {
            true,
            rtt,
            conn.fingerprint,
            "SSH 连接与认证成功 (" + conn.fingerprint + ")"
        };
        return;
    }

    if (job->op == SftpOpKind::EXEC_COMMAND) {
        int clampedTimeoutMs = std::max(2000, std::min(20000, job->timeoutMs));
        LIBSSH2_CHANNEL* channel = libssh2_channel_open_session(conn.session);
        if (channel == nullptr) {
            auto rtt = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now() - start).count();
            job->execResult = {
                false,
                -1,
                "",
                "",
                rtt,
                describeSshSessionError(conn.session, "打开 SSH 执行通道失败")
            };
            return;
        }

        if (libssh2_channel_exec(channel, job->path.c_str()) != 0) {
            auto rtt = std::chrono::duration_cast<std::chrono::milliseconds>(
                std::chrono::steady_clock::now() - start).count();
            std::string execErr = describeSshSessionError(conn.session, "远端执行命令失败");
            libssh2_channel_free(channel);
            job->execResult = { false, -1, "", "", rtt, execErr };
            return;
        }

        libssh2_session_set_blocking(conn.session, 0);
        auto execStart = std::chrono::steady_clock::now();
        auto deadline = execStart + std::chrono::milliseconds(clampedTimeoutMs);
        std::string stdoutBuf;
        std::string stderrBuf;
        bool stdoutTruncated = false;
        bool stderrTruncated = false;
        bool timedOut = false;
        std::string ioErr;
        char buf[4096];

        while (true) {
            bool readAny = false;
            bool hitIoError = false;
            while (true) {
                ssize_t n = libssh2_channel_read(channel, buf, sizeof(buf));
                if (n > 0) {
                    readAny = true;
                    size_t nSize = static_cast<size_t>(n);
                    if (stdoutBuf.size() < kMaxExecStdoutBytes) {
                        size_t take = std::min(nSize, kMaxExecStdoutBytes - stdoutBuf.size());
                        stdoutBuf.append(buf, take);
                        if (take < nSize) {
                            stdoutTruncated = true;
                        }
                    } else {
                        stdoutTruncated = true;
                    }
                } else if (n == LIBSSH2_ERROR_EAGAIN || n == 0) {
                    break;
                } else {
                    ioErr = describeSshSessionError(conn.session, "读取标准输出失败");
                    hitIoError = true;
                    break;
                }
            }

            while (!hitIoError) {
                ssize_t n = libssh2_channel_read_stderr(channel, buf, sizeof(buf));
                if (n > 0) {
                    readAny = true;
                    size_t nSize = static_cast<size_t>(n);
                    if (stderrBuf.size() < kMaxExecStderrBytes) {
                        size_t take = std::min(nSize, kMaxExecStderrBytes - stderrBuf.size());
                        stderrBuf.append(buf, take);
                        if (take < nSize) {
                            stderrTruncated = true;
                        }
                    } else {
                        stderrTruncated = true;
                    }
                } else if (n == LIBSSH2_ERROR_EAGAIN || n == 0) {
                    break;
                } else {
                    ioErr = describeSshSessionError(conn.session, "读取错误输出失败");
                    hitIoError = true;
                    break;
                }
            }

            if (hitIoError || libssh2_channel_eof(channel) != 0) {
                break;
            }

            auto now = std::chrono::steady_clock::now();
            if (now >= deadline) {
                timedOut = true;
                break;
            }

            if (!readAny) {
                int remainingMs = static_cast<int>(
                    std::chrono::duration_cast<std::chrono::milliseconds>(deadline - now).count());
                int waitMs = std::max(1, std::min(100, remainingMs));
                int dirs = libssh2_session_block_directions(conn.session);
                struct pollfd pfd {};
                pfd.fd = conn.sockFd;
                pfd.events = POLLIN;
                if ((dirs & LIBSSH2_SESSION_BLOCK_OUTBOUND) != 0) {
                    pfd.events |= POLLOUT;
                }
                int pr = poll(&pfd, 1, waitMs);
                if (pr < 0 && errno != EINTR) {
                    ioErr = std::string("SSH 通道轮询异常: ") + strerror(errno);
                    break;
                }
            }
        }

        int exitCode = -1;
        libssh2_session_set_timeout(conn.session, timedOut ? 500 : 2000);
        libssh2_session_set_blocking(conn.session, 1);
        libssh2_channel_close(channel);
        if (!timedOut && ioErr.empty()) {
            libssh2_channel_wait_closed(channel);
            exitCode = libssh2_channel_get_exit_status(channel);
        }
        libssh2_channel_free(channel);

        if (stdoutBuf.size() > 0) {
            stdoutBuf.resize(utf8SafePrefixLength(stdoutBuf));
        }
        if (stderrBuf.size() > 0) {
            stderrBuf.resize(utf8SafePrefixLength(stderrBuf));
        }
        if (stdoutTruncated) {
            stdoutBuf += "\n...[stdout 已截断，超过 32KB 上限]";
        }
        if (stderrTruncated) {
            stderrBuf += "\n...[stderr 已截断，超过 16KB 上限]";
        }

        auto totalMs = std::chrono::duration_cast<std::chrono::milliseconds>(
            std::chrono::steady_clock::now() - start).count();
        if (timedOut) {
            job->execResult = {
                false,
                exitCode,
                stdoutBuf,
                stderrBuf,
                totalMs,
                "命令执行超时（>" + std::to_string(clampedTimeoutMs) + " ms）"
            };
        } else if (!ioErr.empty()) {
            job->execResult = { false, exitCode, stdoutBuf, stderrBuf, totalMs, ioErr };
        } else {
            job->ok = true;
            job->execResult = { true, exitCode, stdoutBuf, stderrBuf, totalMs, "" };
        }
        return;
    }

    LIBSSH2_SFTP* sftp = libssh2_sftp_init(conn.session);
    if (sftp == nullptr) {
        job->ok = false;
        job->error = describeSshSessionError(conn.session, "初始化 SFTP 子系统失败");
        return;
    }

    runSftpOperation(conn, sftp, job, nullptr, nullptr);
    libssh2_sftp_shutdown(sftp);
}

static void completeAsyncSshWork(napi_env env, napi_status status, void* data) {
    (void)status;
    std::unique_ptr<AsyncOpWork> job(static_cast<AsyncOpWork*>(data));

    if (job->tsfnProgress != nullptr) {
        napi_release_threadsafe_function(job->tsfnProgress, napi_tsfn_release);
        job->tsfnProgress = nullptr;
    }

    if (job->op == SftpOpKind::PROBE) {
        napi_value obj = nullptr;
        napi_create_object(env, &obj);
        napi_value vOk = nullptr, vLatency = nullptr, vFp = nullptr, vMsg = nullptr;
        napi_get_boolean(env, job->probeResult.ok, &vOk);
        napi_create_int64(env, job->probeResult.latencyMs, &vLatency);
        napi_create_string_utf8(env, job->probeResult.fingerprint.c_str(), job->probeResult.fingerprint.size(), &vFp);
        napi_create_string_utf8(env, job->probeResult.message.c_str(), job->probeResult.message.size(), &vMsg);
        napi_set_named_property(env, obj, "ok", vOk);
        napi_set_named_property(env, obj, "latencyMs", vLatency);
        napi_set_named_property(env, obj, "fingerprint", vFp);
        napi_set_named_property(env, obj, "message", vMsg);
        napi_resolve_deferred(env, job->deferred, obj);
    } else if (job->op == SftpOpKind::EXEC_COMMAND) {
        napi_value obj = nullptr;
        napi_create_object(env, &obj);
        napi_value vOk = nullptr, vCode = nullptr, vOut = nullptr, vErrOut = nullptr, vDur = nullptr, vErr = nullptr;
        napi_get_boolean(env, job->execResult.ok, &vOk);
        napi_create_int32(env, job->execResult.exitCode, &vCode);
        napi_create_string_utf8(env, job->execResult.stdoutText.data(), job->execResult.stdoutText.size(), &vOut);
        napi_create_string_utf8(env, job->execResult.stderrText.data(), job->execResult.stderrText.size(), &vErrOut);
        napi_create_int64(env, job->execResult.durationMs, &vDur);
        napi_create_string_utf8(env, job->execResult.error.c_str(), job->execResult.error.size(), &vErr);
        napi_set_named_property(env, obj, "ok", vOk);
        napi_set_named_property(env, obj, "exitCode", vCode);
        napi_set_named_property(env, obj, "stdout", vOut);
        napi_set_named_property(env, obj, "stderr", vErrOut);
        napi_set_named_property(env, obj, "durationMs", vDur);
        napi_set_named_property(env, obj, "error", vErr);
        napi_resolve_deferred(env, job->deferred, obj);
    } else if (!job->ok) {
        napi_value msg = nullptr;
        napi_create_string_utf8(env, job->error.c_str(), job->error.size(), &msg);
        napi_value errObj = nullptr;
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, job->deferred, errObj);
    } else if (job->op == SftpOpKind::LIST_DIR) {
        napi_value arr = nullptr;
        napi_create_array_with_length(env, job->entries.size(), &arr);
        for (size_t i = 0; i < job->entries.size(); ++i) {
            napi_set_element(env, arr, static_cast<uint32_t>(i), createSshEntryObject(env, job->entries[i]));
        }
        napi_resolve_deferred(env, job->deferred, arr);
    } else if (job->op == SftpOpKind::LIST_DIR_RESOLVED) {
        napi_value obj = nullptr;
        napi_create_object(env, &obj);
        napi_value vPath = nullptr;
        napi_create_string_utf8(env, job->textResult.c_str(), job->textResult.size(), &vPath);
        napi_value arr = nullptr;
        napi_create_array_with_length(env, job->entries.size(), &arr);
        for (size_t i = 0; i < job->entries.size(); ++i) {
            napi_set_element(env, arr, static_cast<uint32_t>(i), createSshEntryObject(env, job->entries[i]));
        }
        napi_set_named_property(env, obj, "resolvedPath", vPath);
        napi_set_named_property(env, obj, "entries", arr);
        napi_resolve_deferred(env, job->deferred, obj);
    } else if (job->op == SftpOpKind::READ_FILE) {
        napi_value strVal = nullptr;
        napi_create_string_utf8(env, job->textResult.data(), job->textResult.size(), &strVal);
        napi_resolve_deferred(env, job->deferred, strVal);
    } else if (job->op == SftpOpKind::DOWNLOAD_TO_FD || job->op == SftpOpKind::UPLOAD_FROM_FD) {
        napi_value numVal = nullptr;
        napi_create_int64(env, job->bytesTransferred, &numVal);
        napi_resolve_deferred(env, job->deferred, numVal);
    } else {
        napi_value undef = nullptr;
        napi_get_undefined(env, &undef);
        napi_resolve_deferred(env, job->deferred, undef);
    }

    napi_delete_async_work(env, job->work);
}

static napi_value enqueueAsyncWork(napi_env env, napi_callback_info info, SftpOpKind op, size_t minArgs) {
    size_t argc = 3;
    napi_value args[3] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    napi_create_promise(env, &deferred, &promise);

    if (argc < minArgs) {
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "参数数量不足", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
        return promise;
    }

    auto* job = new AsyncOpWork();
    job->op = op;
    job->deferred = deferred;
    if (!parseSshConfig(env, args[0], job->config)) {
        delete job;
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "主机地址或用户名不能为空", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
        return promise;
    }

    if (op == SftpOpKind::DOWNLOAD_TO_FD && argc >= 3) {
        job->path = getNapiDirectString(env, args[1]);
        int64_t fdVal = -1;
        napi_get_value_int64(env, args[2], &fdVal);
        job->localFd = static_cast<int>(fdVal);
    } else if (op == SftpOpKind::UPLOAD_FROM_FD && argc >= 3) {
        int64_t fdVal = -1;
        napi_get_value_int64(env, args[1], &fdVal);
        job->localFd = static_cast<int>(fdVal);
        job->path = getNapiDirectString(env, args[2]);
    } else if (op == SftpOpKind::EXEC_COMMAND) {
        job->path = getNapiDirectString(env, args[1]);
        if (argc >= 3 && args[2] != nullptr) {
            napi_valuetype t = napi_undefined;
            if (napi_typeof(env, args[2], &t) == napi_ok && t == napi_number) {
                int64_t tMs = 10000;
                napi_get_value_int64(env, args[2], &tMs);
                job->timeoutMs = static_cast<int>(tMs);
            }
        }
    } else {
        if (minArgs >= 2) {
            job->path = getNapiDirectString(env, args[1]);
        }
        if (minArgs >= 3) {
            job->arg2 = getNapiDirectString(env, args[2]);
        }
    }

    if (op == SftpOpKind::EXEC_COMMAND && trimLine(job->path).empty()) {
        delete job;
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "执行命令不能为空", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
        return promise;
    }

    bool requiresPath = (op == SftpOpKind::READ_FILE || op == SftpOpKind::WRITE_FILE ||
                         op == SftpOpKind::MKDIR || op == SftpOpKind::RENAME ||
                         op == SftpOpKind::CHMOD || op == SftpOpKind::DELETE_PATH ||
                         op == SftpOpKind::DOWNLOAD_TO_FD || op == SftpOpKind::UPLOAD_FROM_FD);
    if (requiresPath && trimLine(job->path).empty()) {
        delete job;
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "远程目标路径不能为空", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
        return promise;
    }

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "OpsPocketSshAsync", NAPI_AUTO_LENGTH, &resourceName);
    if (napi_create_async_work(env, nullptr, resourceName, executeAsyncSshWork, completeAsyncSshWork,
            job, &job->work) != napi_ok ||
        napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->work != nullptr) {
            napi_delete_async_work(env, job->work);
        }
        delete job;
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "调度后台 SSH 任务失败", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
    }

    return promise;
}

static napi_value NapiProbeSsh(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::PROBE, 1);
}
static napi_value NapiSshExec(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::EXEC_COMMAND, 2);
}
static napi_value NapiSftpListDir(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::LIST_DIR, 2);
}
static napi_value NapiSftpListDirResolved(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::LIST_DIR_RESOLVED, 2);
}
static napi_value NapiSftpReadFile(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::READ_FILE, 2);
}
static napi_value NapiSftpWriteFile(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::WRITE_FILE, 3);
}
static napi_value NapiSftpMkdir(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::MKDIR, 2);
}
static napi_value NapiSftpRename(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::RENAME, 3);
}
static napi_value NapiSftpChmod(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::CHMOD, 3);
}
static napi_value NapiSftpDelete(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::DELETE_PATH, 2);
}
static napi_value NapiSftpDownloadToFd(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::DOWNLOAD_TO_FD, 3);
}
static napi_value NapiSftpUploadFromFd(napi_env env, napi_callback_info info) {
    return enqueueAsyncWork(env, info, SftpOpKind::UPLOAD_FROM_FD, 3);
}

static napi_value NapiOpenSftpSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_value invalidRet = nullptr;
    napi_create_int64(env, -1, &invalidRet);
    if (argc < 1) {
        return invalidRet;
    }

    auto ctx = std::make_shared<SftpSessionContext>();
    if (!parseSshConfig(env, args[0], ctx->config)) {
        return invalidRet;
    }

    int64_t sid = 0;
    {
        std::lock_guard<std::mutex> lk(g_sftpSessionsMutex);
        sid = g_nextSftpSessionId++;
        ctx->id = sid;
        g_sftpSessions[sid] = ctx;
    }
    napi_value retVal = nullptr;
    napi_create_int64(env, sid, &retVal);
    return retVal;
}

static napi_value NapiCloseSftpSession(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    if (argc >= 1) {
        int64_t sid = 0;
        napi_get_value_int64(env, args[0], &sid);
        std::shared_ptr<SftpSessionContext> ctx;
        {
            std::lock_guard<std::mutex> lk(g_sftpSessionsMutex);
            auto it = g_sftpSessions.find(sid);
            if (it != g_sftpSessions.end()) {
                ctx = it->second;
                g_sftpSessions.erase(it);
            }
        }
        if (ctx != nullptr) {
            ctx->closed.store(true);
            ctx->cancelTransfer.store(true);
            std::thread([ctx]() {
                std::lock_guard<std::mutex> opLk(ctx->opMutex);
                ctx->dropConnectionLocked();
            }).detach();
        }
    }
    napi_value undef = nullptr;
    napi_get_undefined(env, &undef);
    return undef;
}

static napi_value NapiCancelSftpTransfer(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool cancelled = false;
    if (argc >= 1) {
        int64_t sid = 0;
        napi_get_value_int64(env, args[0], &sid);
        std::shared_ptr<SftpSessionContext> ctx;
        {
            std::lock_guard<std::mutex> lk(g_sftpSessionsMutex);
            auto it = g_sftpSessions.find(sid);
            if (it != g_sftpSessions.end()) {
                ctx = it->second;
            }
        }
        if (ctx != nullptr) {
            ctx->cancelTransfer.store(true);
            cancelled = true;
        }
    }
    napi_value out = nullptr;
    napi_get_boolean(env, cancelled, &out);
    return out;
}

static napi_value enqueueSftpSessionWork(napi_env env, napi_callback_info info, SftpOpKind op, size_t minArgs) {
    size_t argc = 5;
    napi_value args[5] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_deferred deferred = nullptr;
    napi_value promise = nullptr;
    napi_create_promise(env, &deferred, &promise);

    if (argc < minArgs) {
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "参数数量不足", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
        return promise;
    }

    int64_t sid = 0;
    napi_get_value_int64(env, args[0], &sid);
    std::shared_ptr<SftpSessionContext> ctx;
    {
        std::lock_guard<std::mutex> lk(g_sftpSessionsMutex);
        auto it = g_sftpSessions.find(sid);
        if (it != g_sftpSessions.end()) {
            ctx = it->second;
        }
    }
    if (ctx == nullptr || ctx->closed.load()) {
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "SFTP 会话不存在或已关闭", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
        return promise;
    }

    auto* job = new AsyncOpWork();
    job->op = op;
    job->sftpCtx = ctx;
    job->deferred = deferred;

    napi_value progressCb = nullptr;
    if (op == SftpOpKind::DOWNLOAD_TO_FD && argc >= 3) {
        job->path = getNapiDirectString(env, args[1]);
        int64_t fdVal = -1;
        napi_get_value_int64(env, args[2], &fdVal);
        job->localFd = static_cast<int>(fdVal);
        if (argc >= 4) {
            progressCb = args[3];
        }
    } else if (op == SftpOpKind::UPLOAD_FROM_FD && argc >= 3) {
        int64_t fdVal = -1;
        napi_get_value_int64(env, args[1], &fdVal);
        job->localFd = static_cast<int>(fdVal);
        job->path = getNapiDirectString(env, args[2]);
        if (argc >= 4 && args[3] != nullptr) {
            napi_valuetype t = napi_undefined;
            if (napi_typeof(env, args[3], &t) == napi_ok && t == napi_number) {
                napi_get_value_int64(env, args[3], &job->expectedTotalBytes);
            }
        }
        if (argc >= 5) {
            progressCb = args[4];
        }
    } else {
        if (minArgs >= 2) {
            job->path = getNapiDirectString(env, args[1]);
        }
        if (minArgs >= 3) {
            job->arg2 = getNapiDirectString(env, args[2]);
        }
    }

    bool requiresPath = (op == SftpOpKind::READ_FILE || op == SftpOpKind::WRITE_FILE ||
                         op == SftpOpKind::MKDIR || op == SftpOpKind::RENAME ||
                         op == SftpOpKind::CHMOD || op == SftpOpKind::DELETE_PATH ||
                         op == SftpOpKind::DOWNLOAD_TO_FD || op == SftpOpKind::UPLOAD_FROM_FD);
    if (requiresPath && trimLine(job->path).empty()) {
        delete job;
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "远程目标路径不能为空", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
        return promise;
    }

    if (progressCb != nullptr) {
        napi_valuetype cbType = napi_undefined;
        if (napi_typeof(env, progressCb, &cbType) == napi_ok && cbType == napi_function) {
            napi_value cbName = nullptr;
            napi_create_string_utf8(env, "OpsPocketSftpProgress", NAPI_AUTO_LENGTH, &cbName);
            if (napi_create_threadsafe_function(env, progressCb, nullptr, cbName, 0, 1, nullptr, nullptr, nullptr,
                    callTsfnProgress, &job->tsfnProgress) != napi_ok) {
                job->tsfnProgress = nullptr;
            }
        }
    }

    napi_value resourceName = nullptr;
    napi_create_string_utf8(env, "OpsPocketSftpSessionOp", NAPI_AUTO_LENGTH, &resourceName);
    if (napi_create_async_work(env, nullptr, resourceName, executeAsyncSshWork, completeAsyncSshWork,
            job, &job->work) != napi_ok ||
        napi_queue_async_work(env, job->work) != napi_ok) {
        if (job->tsfnProgress != nullptr) {
            napi_release_threadsafe_function(job->tsfnProgress, napi_tsfn_release);
        }
        if (job->work != nullptr) {
            napi_delete_async_work(env, job->work);
        }
        delete job;
        napi_value msg = nullptr, errObj = nullptr;
        napi_create_string_utf8(env, "调度后台 SFTP 会话任务失败", NAPI_AUTO_LENGTH, &msg);
        napi_create_error(env, nullptr, msg, &errObj);
        napi_reject_deferred(env, deferred, errObj);
    }

    return promise;
}

static napi_value NapiSftpSessionListDir(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::LIST_DIR_RESOLVED, 2);
}
static napi_value NapiSftpSessionReadFile(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::READ_FILE, 2);
}
static napi_value NapiSftpSessionWriteFile(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::WRITE_FILE, 3);
}
static napi_value NapiSftpSessionMkdir(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::MKDIR, 2);
}
static napi_value NapiSftpSessionRename(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::RENAME, 3);
}
static napi_value NapiSftpSessionChmod(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::CHMOD, 3);
}
static napi_value NapiSftpSessionDelete(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::DELETE_PATH, 2);
}
static napi_value NapiSftpSessionDownload(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::DOWNLOAD_TO_FD, 3);
}
static napi_value NapiSftpSessionUpload(napi_env env, napi_callback_info info) {
    return enqueueSftpSessionWork(env, info, SftpOpKind::UPLOAD_FROM_FD, 3);
}

static napi_value NapiListKnownHosts(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    napi_value arr = nullptr;
    napi_create_array(env, &arr);
    if (argc < 1) {
        return arr;
    }
    std::string path = getNapiDirectString(env, args[0]);
    if (path.empty()) {
        return arr;
    }

    std::lock_guard<std::mutex> lock(g_knownHostsMutex);
    std::ifstream in(path);
    if (!in.is_open()) {
        return arr;
    }
    uint32_t idx = 0;
    std::string line;
    while (std::getline(in, line)) {
        std::string clean = trimLine(line);
        if (clean.empty() || clean[0] == '#') {
            continue;
        }
        std::istringstream iss(clean);
        std::string fTarget, fType, fFp;
        if (!(iss >> fTarget >> fType >> fFp)) {
            continue;
        }
        std::string host = fTarget;
        int64_t port = 22;
        if (!fTarget.empty() && fTarget[0] == '[') {
            size_t closePos = fTarget.rfind("]:");
            if (closePos != std::string::npos && closePos > 1) {
                host = fTarget.substr(1, closePos - 1);
                std::string portStr = fTarget.substr(closePos + 2);
                char* endPtr = nullptr;
                long parsed = strtol(portStr.c_str(), &endPtr, 10);
                if (endPtr != portStr.c_str() && *endPtr == '\0' && parsed >= 1 && parsed <= 65535) {
                    port = static_cast<int64_t>(parsed);
                }
            }
        }
        napi_value item = nullptr;
        napi_create_object(env, &item);
        napi_value vTarget = nullptr, vHost = nullptr, vPort = nullptr, vType = nullptr, vFp = nullptr;
        napi_create_string_utf8(env, fTarget.c_str(), fTarget.size(), &vTarget);
        napi_create_string_utf8(env, host.c_str(), host.size(), &vHost);
        napi_create_int64(env, port, &vPort);
        napi_create_string_utf8(env, fType.c_str(), fType.size(), &vType);
        napi_create_string_utf8(env, fFp.c_str(), fFp.size(), &vFp);
        napi_set_named_property(env, item, "target", vTarget);
        napi_set_named_property(env, item, "host", vHost);
        napi_set_named_property(env, item, "port", vPort);
        napi_set_named_property(env, item, "keyType", vType);
        napi_set_named_property(env, item, "fingerprint", vFp);
        napi_set_element(env, arr, idx++, item);
    }
    return arr;
}

static napi_value NapiGenerateEd25519Keypair(napi_env env, napi_callback_info info) {
    size_t argc = 2;
    napi_value args[2] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);

    std::string comment = (argc >= 1 && args[0] != nullptr) ? trimLine(getNapiDirectString(env, args[0])) : "opspocket";
    if (comment.empty()) {
        comment = "opspocket";
    }
    std::string passphrase = (argc >= 2 && args[1] != nullptr) ? getNapiDirectString(env, args[1]) : "";

    napi_value resObj = nullptr;
    napi_create_object(env, &resObj);
    auto setResult = [&](bool ok, const std::string& priv, const std::string& pub,
                         const std::string& fp, const std::string& err) -> napi_value {
        napi_value vOk = nullptr, vPriv = nullptr, vPub = nullptr, vFp = nullptr, vErr = nullptr;
        napi_get_boolean(env, ok, &vOk);
        napi_create_string_utf8(env, priv.c_str(), priv.size(), &vPriv);
        napi_create_string_utf8(env, pub.c_str(), pub.size(), &vPub);
        napi_create_string_utf8(env, fp.c_str(), fp.size(), &vFp);
        napi_create_string_utf8(env, err.c_str(), err.size(), &vErr);
        napi_set_named_property(env, resObj, "ok", vOk);
        napi_set_named_property(env, resObj, "privateKeyPem", vPriv);
        napi_set_named_property(env, resObj, "publicKeyOpenSsh", vPub);
        napi_set_named_property(env, resObj, "fingerprint", vFp);
        napi_set_named_property(env, resObj, "error", vErr);
        return resObj;
    };

    EVP_PKEY_CTX* pctx = EVP_PKEY_CTX_new_id(EVP_PKEY_ED25519, nullptr);
    if (pctx == nullptr) {
        secureZeroString(passphrase);
        return setResult(false, "", "", "", "初始化 OpenSSL Ed25519 上下文失败");
    }
    EVP_PKEY* pkey = nullptr;
    if (EVP_PKEY_keygen_init(pctx) <= 0 || EVP_PKEY_keygen(pctx, &pkey) <= 0 || pkey == nullptr) {
        EVP_PKEY_CTX_free(pctx);
        secureZeroString(passphrase);
        return setResult(false, "", "", "", "生成 Ed25519 密钥对失败");
    }
    EVP_PKEY_CTX_free(pctx);

    unsigned char pubRaw[32] = {0};
    size_t pubLen = sizeof(pubRaw);
    if (EVP_PKEY_get_raw_public_key(pkey, pubRaw, &pubLen) != 1 || pubLen != 32) {
        EVP_PKEY_free(pkey);
        secureZeroString(passphrase);
        return setResult(false, "", "", "", "导出 Ed25519 公钥字节失败");
    }

    // Build OpenSSH ssh-ed25519 wire blob: u32(11) + "ssh-ed25519" + u32(32) + pubRaw[32]
    std::string wire;
    wire.reserve(51);
    const char typeTag[11] = { 's','s','h','-','e','d','2','5','5','1','9' };
    auto appendU32 = [&wire](uint32_t v) {
        wire.push_back(static_cast<char>((v >> 24) & 0xFF));
        wire.push_back(static_cast<char>((v >> 16) & 0xFF));
        wire.push_back(static_cast<char>((v >> 8) & 0xFF));
        wire.push_back(static_cast<char>(v & 0xFF));
    };
    appendU32(11);
    wire.append(typeTag, 11);
    appendU32(32);
    wire.append(reinterpret_cast<const char*>(pubRaw), 32);

    unsigned char b64Buf[128] = {0};
    int b64Len = EVP_EncodeBlock(b64Buf, reinterpret_cast<const unsigned char*>(wire.data()), static_cast<int>(wire.size()));
    std::string pubOpenSsh = (b64Len > 0)
        ? ("ssh-ed25519 " + std::string(reinterpret_cast<const char*>(b64Buf), static_cast<size_t>(b64Len)) + " " + comment)
        : "";
    std::string fingerprint = computeSha256Fingerprint(wire.data(), wire.size());

    BIO* bio = BIO_new(BIO_s_mem());
    if (bio == nullptr) {
        EVP_PKEY_free(pkey);
        secureZeroString(passphrase);
        return setResult(false, "", "", "", "创建内存 BIO 失败");
    }
    int writeRc = 0;
    if (passphrase.empty()) {
        writeRc = PEM_write_bio_PrivateKey(bio, pkey, nullptr, nullptr, 0, nullptr, nullptr);
    } else {
        writeRc = PEM_write_bio_PrivateKey(
            bio,
            pkey,
            EVP_aes_256_cbc(),
            const_cast<unsigned char*>(reinterpret_cast<const unsigned char*>(passphrase.data())),
            static_cast<int>(passphrase.size()),
            nullptr,
            nullptr
        );
    }
    EVP_PKEY_free(pkey);
    secureZeroString(passphrase);

    if (writeRc != 1) {
        BIO_free(bio);
        return setResult(false, "", "", "", "编码 PKCS#8 PEM 私钥失败");
    }

    BUF_MEM* bptr = nullptr;
    BIO_get_mem_ptr(bio, &bptr);
    std::string privPem;
    if (bptr != nullptr && bptr->data != nullptr && bptr->length > 0) {
        privPem.assign(bptr->data, bptr->length);
    }
    BIO_free(bio);

    if (privPem.empty() || pubOpenSsh.empty()) {
        secureZeroString(privPem);
        return setResult(false, "", "", "", "生成的密钥内容为空");
    }
    napi_value out = setResult(true, privPem, pubOpenSsh, fingerprint, "");
    secureZeroString(privPem);
    return out;
}

static napi_value NapiRemoveKnownHost(napi_env env, napi_callback_info info) {
    size_t argc = 3;
    napi_value args[3] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool removed = false;
    if (argc >= 3) {
        std::string path = getNapiDirectString(env, args[0]);
        std::string host = getNapiDirectString(env, args[1]);
        int64_t port = 22;
        napi_get_value_int64(env, args[2], &port);
        removed = removeKnownHostEntry(path, host, static_cast<int>(port));
    }
    napi_value out = nullptr;
    napi_get_boolean(env, removed, &out);
    return out;
}

static napi_value NapiClearKnownHosts(napi_env env, napi_callback_info info) {
    size_t argc = 1;
    napi_value args[1] = { nullptr };
    napi_get_cb_info(env, info, &argc, args, nullptr, nullptr);
    bool cleared = false;
    if (argc >= 1) {
        std::string path = getNapiDirectString(env, args[0]);
        if (!path.empty()) {
            std::lock_guard<std::mutex> lock(g_knownHostsMutex);
            std::ofstream out(path, std::ios::trunc);
            cleared = out.is_open();
        }
    }
    napi_value out = nullptr;
    napi_get_boolean(env, cleared, &out);
    return out;
}

static napi_value Init(napi_env env, napi_value exports) {
    ensureLibssh2Init();
    napi_property_descriptor desc[] = {
        { "openShell", nullptr, NapiOpenShell, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "writeShell", nullptr, NapiWriteShell, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "resizeShell", nullptr, NapiResizeShell, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "closeShell", nullptr, NapiCloseShell, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "probeSsh", nullptr, NapiProbeSsh, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sshExec", nullptr, NapiSshExec, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpListDir", nullptr, NapiSftpListDir, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpListDirResolved", nullptr, NapiSftpListDirResolved, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpReadFile", nullptr, NapiSftpReadFile, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpWriteFile", nullptr, NapiSftpWriteFile, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpMkdir", nullptr, NapiSftpMkdir, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpRename", nullptr, NapiSftpRename, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpChmod", nullptr, NapiSftpChmod, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpDelete", nullptr, NapiSftpDelete, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpDownloadToFd", nullptr, NapiSftpDownloadToFd, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpUploadFromFd", nullptr, NapiSftpUploadFromFd, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "openSftpSession", nullptr, NapiOpenSftpSession, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "closeSftpSession", nullptr, NapiCloseSftpSession, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "cancelSftpTransfer", nullptr, NapiCancelSftpTransfer, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionListDir", nullptr, NapiSftpSessionListDir, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionReadFile", nullptr, NapiSftpSessionReadFile, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionWriteFile", nullptr, NapiSftpSessionWriteFile, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionMkdir", nullptr, NapiSftpSessionMkdir, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionRename", nullptr, NapiSftpSessionRename, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionChmod", nullptr, NapiSftpSessionChmod, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionDelete", nullptr, NapiSftpSessionDelete, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionDownload", nullptr, NapiSftpSessionDownload, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "sftpSessionUpload", nullptr, NapiSftpSessionUpload, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "listKnownHosts", nullptr, NapiListKnownHosts, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "removeKnownHost", nullptr, NapiRemoveKnownHost, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "clearKnownHosts", nullptr, NapiClearKnownHosts, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "generateEd25519Keypair", nullptr, NapiGenerateEd25519Keypair, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "localSysInfo", nullptr, opspocket_local::NapiLocalSysInfo, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "localNetworkInterfaces", nullptr, opspocket_local::NapiLocalNetworkInterfaces, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "localDnsResolve", nullptr, opspocket_local::NapiLocalDnsResolve, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "localPingOnce", nullptr, opspocket_local::NapiLocalPingOnce, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "localScanPorts", nullptr, opspocket_local::NapiLocalScanPorts, nullptr, nullptr, nullptr, napi_default, nullptr },
        { "localInspectX509Cert", nullptr, opspocket_local::NapiLocalInspectX509Cert, nullptr, nullptr, nullptr, napi_default, nullptr }
    };
    napi_define_properties(env, exports, sizeof(desc) / sizeof(desc[0]), desc);
    return exports;
}

static napi_module g_opspocketSshModule = {
    1,
    0,
    nullptr,
    Init,
    "opspocket_ssh",
    ((void*)0),
    { 0 },
};

extern "C" __attribute__((constructor)) void RegisterOpsPocketSshModule(void) {
    napi_module_register(&g_opspocketSshModule);
}

} // namespace
