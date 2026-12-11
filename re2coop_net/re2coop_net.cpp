#define WIN32_LEAN_AND_MEAN
#include <windows.h>
#include <winsock2.h>
#include <ws2tcpip.h>
#include <filesystem>
#include <fstream>
#include <string>
#include <string_view>
#include <atomic>
#include <chrono>
#include <thread>
#include <cstdint>
#include <cstring>

#pragma comment(lib, "Ws2_32.lib")

namespace {
// LAN-only transport for the RE2 HUNK input replication prototype.
std::atomic<bool> g_stop{false};
HMODULE g_module{};

struct Config {
    bool enabled{};
    bool host{};
    std::string host_ip;
    std::string room{"RE2LAN"};
    uint16_t port{27020};
    bool operator==(const Config& o) const {
        return enabled == o.enabled && host == o.host && host_ip == o.host_ip &&
               room == o.room && port == o.port;
    }
    bool operator!=(const Config& o) const { return !(*this == o); }
};

#pragma pack(push, 1)
struct WireHeader {
    char magic[4];
    uint32_t room_hash;
    uint32_t sequence;
    uint16_t payload_size;
};
#pragma pack(pop)

std::filesystem::path g_data, g_config, g_out, g_in, g_status, g_log;

uint32_t hash_room(std::string_view s) {
    uint32_t h = 2166136261u;
    for (unsigned char c : s) { h ^= c; h *= 16777619u; }
    return h;
}

void log_line(const std::string& s) {
    try { std::ofstream f(g_log, std::ios::binary | std::ios::app); if (f) f << s << "\r\n"; } catch (...) {}
}

std::string trim(std::string s) {
    const auto a = s.find_first_not_of(" \t\r\n");
    if (a == std::string::npos) return {};
    const auto b = s.find_last_not_of(" \t\r\n");
    return s.substr(a, b - a + 1);
}

Config read_config() {
    Config c{};
    try {
        std::ifstream f(g_config, std::ios::binary);
        std::string line;
        while (std::getline(f, line)) {
            line = trim(line);
            if (line.empty() || line[0] == '#' || line[0] == ';') continue;
            const auto p = line.find('=');
            if (p == std::string::npos) continue;
            const auto k = trim(line.substr(0, p));
            const auto v = trim(line.substr(p + 1));
            if (k == "enabled") c.enabled = (v == "1" || v == "true");
            else if (k == "role") c.host = (v == "host");
            else if (k == "host_ip") c.host_ip = v;
            else if (k == "room") c.room = v.empty() ? "RE2LAN" : v;
            else if (k == "port") {
                try { const auto n = std::stoi(v); if (n > 0 && n <= 65535) c.port = static_cast<uint16_t>(n); } catch (...) {}
            }
        }
    } catch (...) {}
    return c;
}

std::string read_outgoing() {
    try {
        std::ifstream f(g_out, std::ios::binary);
        if (!f) return {};
        f.seekg(0, std::ios::end);
        const auto n = f.tellg();
        if (n <= 1 || n > 12000) return {};
        f.seekg(0, std::ios::beg);
        std::string s(static_cast<size_t>(n), '\0');
        f.read(s.data(), n);
        if (!f) return {};
        const auto first = s.find_first_not_of(" \t\r\n");
        const auto last = s.find_last_not_of(" \t\r\n");
        if (first == std::string::npos || last == std::string::npos) return {};
        s = s.substr(first, last - first + 1);
        if (s.empty() || s.front() != '{' || s.back() != '}') return {};
        return s;
    } catch (...) { return {}; }
}

void write_atomic(const std::filesystem::path& path, const std::string& data) {
    try {
        auto tmp = path; tmp += L".tmp";
        {
            std::ofstream f(tmp, std::ios::binary | std::ios::trunc);
            if (!f) return;
            f.write(data.data(), static_cast<std::streamsize>(data.size()));
            f.flush();
            if (!f) return;
        }
        MoveFileExW(tmp.c_str(), path.c_str(), MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH);
    } catch (...) {}
}
void write_status(const std::string& s) { write_atomic(g_status, s + "\r\n"); }

bool same_endpoint(const sockaddr_in& a, const sockaddr_in& b) {
    return a.sin_addr.s_addr == b.sin_addr.s_addr && a.sin_port == b.sin_port;
}
std::string ip_text(const sockaddr_in& a) {
    char b[INET_ADDRSTRLEN]{};
    inet_ntop(AF_INET, const_cast<in_addr*>(&a.sin_addr), b, sizeof(b));
    return b;
}

SOCKET open_socket(const Config& c, sockaddr_in& target, bool& target_valid) {
    target_valid = false;
    SOCKET s = ::socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP);
    if (s == INVALID_SOCKET) return INVALID_SOCKET;
    DWORD timeout = 10;
    setsockopt(s, SOL_SOCKET, SO_RCVTIMEO, reinterpret_cast<const char*>(&timeout), sizeof(timeout));
    sockaddr_in local{};
    local.sin_family = AF_INET;
    local.sin_addr.s_addr = htonl(INADDR_ANY);
    local.sin_port = htons(c.host ? c.port : 0);
    if (bind(s, reinterpret_cast<sockaddr*>(&local), sizeof(local)) == SOCKET_ERROR) {
        closesocket(s); return INVALID_SOCKET;
    }
    if (!c.host) {
        target = {};
        target.sin_family = AF_INET;
        target.sin_port = htons(c.port);
        if (c.host_ip.empty() || inet_pton(AF_INET, c.host_ip.c_str(), &target.sin_addr) != 1) {
            closesocket(s); return INVALID_SOCKET;
        }
        target_valid = true;
    }
    return s;
}

void worker() {
    wchar_t module_path[32768]{};
    GetModuleFileNameW(g_module, module_path, static_cast<DWORD>(_countof(module_path)));
    const auto framework = std::filesystem::path(module_path).parent_path().parent_path();
    g_data = framework / L"data";
    g_config = g_data / L"re2coop_net_config.ini";
    g_out = g_data / L"re2coop_net_out.json";
    g_in = g_data / L"re2coop_net_in.json";
    g_status = g_data / L"re2coop_net_status.txt";
    g_log = g_data / L"re2coop_net.log";
    try { std::filesystem::create_directories(g_data); } catch (...) {}

    WSADATA wsa{};
    if (WSAStartup(MAKEWORD(2, 2), &wsa) != 0) { write_status("ERROR: WSAStartup failed"); return; }

    Config active{};
    bool have_config = false;
    SOCKET sock = INVALID_SOCKET;
    sockaddr_in target{}, peer{};
    bool target_valid = false, peer_valid = false, have_rx_seq = false, received_any = false;
    uint32_t sequence = 0, last_rx_seq = 0;
    auto last_peer = std::chrono::steady_clock::now();
    auto next_send = last_peer, next_status = last_peer;
    log_line("RE2 LAN transport started");

    while (!g_stop.load()) {
        const Config current = read_config();
        if (!have_config || current != active) {
            if (sock != INVALID_SOCKET) { closesocket(sock); sock = INVALID_SOCKET; }
            active = current; have_config = true; peer_valid = false; target_valid = false; have_rx_seq = false; received_any = false;
            if (active.enabled) {
                sock = open_socket(active, target, target_valid);
                if (sock == INVALID_SOCKET) {
                    write_status(active.host ? "ERROR: cannot bind UDP port" : "ERROR: invalid host IP or cannot open UDP");
                    log_line("Socket setup failed");
                } else {
                    write_status(active.host ? "HOST: waiting for player 2" : "CLIENT: connecting to host");
                    log_line(active.host ? "Host socket ready" : "Client socket ready");
                }
            } else write_status("DISABLED: set enabled=1 in re2coop_net_config.ini");
            next_send = std::chrono::steady_clock::now();
        }

        if (sock == INVALID_SOCKET) { std::this_thread::sleep_for(std::chrono::milliseconds(100)); continue; }

        char buffer[12032]{};
        sockaddr_in from{};
        int from_len = sizeof(from);
        const int got = recvfrom(sock, buffer, sizeof(buffer), 0, reinterpret_cast<sockaddr*>(&from), &from_len);
        if (!active.host && have_rx_seq &&
            std::chrono::steady_clock::now() - last_peer >= std::chrono::seconds(8)) {
            have_rx_seq = false;
            received_any = false;
            log_line("Host timed out; accepting a new sequence");
        }

        if (got >= static_cast<int>(sizeof(WireHeader))) {
            WireHeader h{};
            std::memcpy(&h, buffer, sizeof(h));
            const size_t expected = sizeof(WireHeader) + h.payload_size;
            bool valid = std::memcmp(h.magic, "R2N1", 4) == 0 &&
                         h.room_hash == hash_room(active.room) &&
                         h.payload_size > 1 && h.payload_size <= 12000 &&
                         expected == static_cast<size_t>(got);
            if (!active.host) valid = valid && target_valid && same_endpoint(from, target);
            if (active.host && peer_valid && std::chrono::steady_clock::now() - last_peer < std::chrono::seconds(8))
                valid = valid && same_endpoint(from, peer);

            if (valid && (!have_rx_seq || static_cast<int32_t>(h.sequence - last_rx_seq) > 0)) {
                if (active.host && (!peer_valid || std::chrono::steady_clock::now() - last_peer >= std::chrono::seconds(8))) {
                    peer = from; peer_valid = true; have_rx_seq = false; received_any = false;
                    log_line("Client connected from " + ip_text(peer));
                }
                if (!active.host || same_endpoint(from, peer)) {
                    last_rx_seq = h.sequence; have_rx_seq = true; received_any = true; last_peer = std::chrono::steady_clock::now();
                    write_atomic(g_in, std::string(buffer + sizeof(WireHeader), h.payload_size));
                }
            }
        }

        const auto now = std::chrono::steady_clock::now();
        if (active.host && peer_valid && now - last_peer >= std::chrono::seconds(8)) {
            peer_valid = false; have_rx_seq = false; received_any = false;
            log_line("Client timed out");
        }
        if (now >= next_send) {
            next_send = now + std::chrono::milliseconds(50);
            const bool can_send = active.host ? peer_valid : target_valid;
            if (can_send) {
                const std::string payload = read_outgoing();
                if (!payload.empty()) {
                    WireHeader h{{'R','2','N','1'}, hash_room(active.room), ++sequence, static_cast<uint16_t>(payload.size())};
                    char packet[12032]{};
                    std::memcpy(packet, &h, sizeof(h));
                    std::memcpy(packet + sizeof(h), payload.data(), payload.size());
                    const sockaddr_in& dest = active.host ? peer : target;
                    sendto(sock, packet, static_cast<int>(sizeof(h) + payload.size()), 0,
                           reinterpret_cast<const sockaddr*>(&dest), sizeof(dest));
                }
            }
        }
        if (now >= next_status) {
            next_status = now + std::chrono::seconds(1);
            std::string status = active.host
                ? (peer_valid ? "HOST: connected to " + ip_text(peer) : "HOST: waiting for player 2")
                : "CLIENT: sending to " + active.host_ip;
            if (received_any && now - last_peer < std::chrono::seconds(3)) status += " | link OK";
            write_status(status);
        }
    }
    if (sock != INVALID_SOCKET) closesocket(sock);
    WSACleanup();
    log_line("RE2 LAN transport stopped");
}
}

BOOL APIENTRY DllMain(HMODULE module, DWORD reason, LPVOID) {
    if (reason == DLL_PROCESS_ATTACH) {
        g_module = module;
        DisableThreadLibraryCalls(module);
        HANDLE thread = CreateThread(nullptr, 0, [](LPVOID) -> DWORD { worker(); return 0; }, nullptr, 0, nullptr);
        if (thread) CloseHandle(thread);
    } else if (reason == DLL_PROCESS_DETACH) g_stop.store(true);
    return TRUE;
}
