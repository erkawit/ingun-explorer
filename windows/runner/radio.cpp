#include "radio.h"

#include <winsock2.h>
#include <windows.h>
#include <bcrypt.h>
#include <wlanapi.h>

#include <winrt/Windows.Devices.Bluetooth.Advertisement.h>
#include <winrt/Windows.Devices.Bluetooth.GenericAttributeProfile.h>
#include <winrt/Windows.Devices.Bluetooth.h>
#include <winrt/Windows.Devices.Enumeration.h>
#include <winrt/Windows.Devices.Radios.h>
#include <winrt/Windows.Devices.WiFiDirect.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Security.Credentials.h>
#include <winrt/Windows.Storage.Streams.h>

#include <atomic>
#include <chrono>
#include <condition_variable>
#include <deque>
#include <map>
#include <memory>
#include <mutex>
#include <thread>

#pragma comment(lib, "bcrypt.lib")

namespace bt = winrt::Windows::Devices::Bluetooth;
namespace adv = winrt::Windows::Devices::Bluetooth::Advertisement;
namespace gatt = winrt::Windows::Devices::Bluetooth::GenericAttributeProfile;
namespace wfd = winrt::Windows::Devices::WiFiDirect;
namespace radios = winrt::Windows::Devices::Radios;
using winrt::Windows::Foundation::AsyncStatus;
using winrt::Windows::Storage::Streams::DataReader;
using winrt::Windows::Storage::Streams::DataWriter;
using winrt::Windows::Storage::Streams::IBuffer;
using namespace std::chrono_literals;

namespace {

constexpr winrt::guid kService{0x6b1f0001, 0x5c1a, 0x4e0f, {0x9d, 0x57, 0x1e, 0x6a, 0x5f, 0x0c, 0x1d, 0x2e}};
constexpr winrt::guid kCall{0x6b1f0002, 0x5c1a, 0x4e0f, {0x9d, 0x57, 0x1e, 0x6a, 0x5f, 0x0c, 0x1d, 0x2e}};
constexpr winrt::guid kAnswer{0x6b1f0003, 0x5c1a, 0x4e0f, {0x9d, 0x57, 0x1e, 0x6a, 0x5f, 0x0c, 0x1d, 0x2e}};

using Task = std::function<void()>;
using Bytes = std::vector<uint8_t>;

// ---- threads

RadioEvents g_events;
HWND g_post = nullptr;
constexpr UINT kRun = WM_APP + 1;

LRESULT CALLBACK PostProc(HWND w, UINT m, WPARAM a, LPARAM b) {
  if (m == kRun) {
    std::unique_ptr<Task> t(reinterpret_cast<Task*>(b));
    (*t)();
    return 0;
  }
  return DefWindowProc(w, m, a, b);
}

// Runs something on the main thread, where Flutter lives.
void OnMain(Task t) {
  auto* p = new Task(std::move(t));
  if (!PostMessage(g_post, kRun, 0, reinterpret_cast<LPARAM>(p))) delete p;
}

// Runs tasks one after another on its own thread, where waiting is fine.
class Worker {
 public:
  void Add(Task t) {
    std::lock_guard<std::mutex> l(lock_);
    if (!thread_.joinable()) thread_ = std::thread([this] { Loop(); });
    tasks_.push_back(std::move(t));
    wake_.notify_one();
  }
  void Finish() {
    {
      std::lock_guard<std::mutex> l(lock_);
      stop_ = true;
      wake_.notify_one();
    }
    if (thread_.joinable()) thread_.join();
  }

 private:
  void Loop() {
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    while (true) {
      Task t;
      {
        std::unique_lock<std::mutex> l(lock_);
        wake_.wait(l, [this] { return stop_ || !tasks_.empty(); });
        if (tasks_.empty()) break;
        t = std::move(tasks_.front());
        tasks_.pop_front();
      }
      try {
        t();
      } catch (...) {
      }
    }
    winrt::uninit_apartment();
  }
  std::mutex lock_;
  std::condition_variable wake_;
  std::deque<Task> tasks_;
  std::thread thread_;
  bool stop_ = false;
};

Worker g_near;  // being found and finding
Worker g_talk;  // messages to others
Worker g_wifi;
std::atomic<bool> g_leaving{false};

struct Failure {
  std::string why;
};

// Waits for a system call, but never forever.
template <typename Op>
auto Wait(const Op& op, std::chrono::milliseconds most = 8s) {
  if (op.wait_for(most) == AsyncStatus::Started) {
    op.Cancel();
    throw Failure{"No answer over Bluetooth"};
  }
  return op.GetResults();
}

Bytes ToBytes(const IBuffer& b) {
  Bytes out(b ? b.Length() : 0);
  if (!out.empty()) DataReader::FromBuffer(b).ReadBytes(out);
  return out;
}

IBuffer ToBuffer(const uint8_t* data, size_t size) {
  DataWriter w;
  w.WriteBytes(winrt::array_view<const uint8_t>(data, data + size));
  return w.DetachBuffer();
}

// ---- being found and finding

bt::BluetoothAdapter g_adapter{nullptr};
radios::Radio g_radio{nullptr};
winrt::event_token g_radio_changed{};
gatt::GattServiceProvider g_provider{nullptr};
adv::BluetoothLEAdvertisementWatcher g_watcher{nullptr};
bool g_visible = false;

std::mutex g_box;
std::map<std::wstring, Bytes> g_inbox, g_outbox;
std::map<uint64_t, std::chrono::steady_clock::time_point> g_told;

std::wstring Who(const gatt::GattSession& s) { return std::wstring(s.DeviceId().Id()); }

void Written(const gatt::GattLocalCharacteristic&, const gatt::GattWriteRequestedEventArgs& args) {
  auto deferral = args.GetDeferral();
  try {
    auto who = Who(args.Session());
    auto request = args.GetRequestAsync().get();
    if (request) {
      auto v = ToBytes(request.Value());
      if (request.Option() == gatt::GattWriteOption::WriteWithResponse) request.Respond();
      if (!v.empty()) {
        Bytes whole;
        {
          std::lock_guard<std::mutex> l(g_box);
          if (v[0] & 1) {
            g_outbox.erase(who);
            g_inbox[who] = {};
          }
          auto it = g_inbox.find(who);
          if (it != g_inbox.end()) {
            if (it->second.size() + v.size() > 4096) {
              g_inbox.erase(it);
            } else {
              it->second.insert(it->second.end(), v.begin() + 1, v.end());
              if (v[0] & 2) {
                whole = std::move(it->second);
                g_inbox.erase(it);
              }
            }
          }
        }
        if (!whole.empty()) {
          OnMain([who, whole] {
            g_events.call(whole, [who](Bytes answer) {
              std::lock_guard<std::mutex> l(g_box);
              if (g_outbox.size() > 50) g_outbox.clear();
              g_outbox[who] = std::move(answer);
            });
          });
        }
      }
    }
  } catch (...) {
  }
  deferral.Complete();
}

void Read(const gatt::GattLocalCharacteristic&, const gatt::GattReadRequestedEventArgs& args) {
  auto deferral = args.GetDeferral();
  try {
    auto who = Who(args.Session());
    auto request = args.GetRequestAsync().get();
    if (request) {
      Bytes a;
      {
        std::lock_guard<std::mutex> l(g_box);
        auto it = g_outbox.find(who);
        if (it != g_outbox.end()) a = it->second;
      }
      size_t at = std::min<size_t>(request.Offset(), a.size());
      request.RespondWithValue(ToBuffer(a.data() + at, a.size() - at));
    }
  } catch (...) {
  }
  deferral.Complete();
}

void Heard(const adv::BluetoothLEAdvertisementWatcher&, const adv::BluetoothLEAdvertisementReceivedEventArgs& args) {
  uint64_t address = args.BluetoothAddress();
  auto now = std::chrono::steady_clock::now();
  {
    std::lock_guard<std::mutex> l(g_box);
    auto it = g_told.find(address);
    if (it != g_told.end() && now - it->second < 3s) return;
    if (g_told.size() > 500) g_told.clear();
    g_told[address] = now;
  }
  // The kind of address (public or random) is needed to call back.
  std::string who = std::to_string(address) + ":" + std::to_string(static_cast<int>(args.BluetoothAddressType()));
  OnMain([who] { g_events.seen(who); });
}

std::string Begin() {
  if (!g_adapter) {
    g_adapter = Wait(bt::BluetoothAdapter::GetDefaultAsync());
    if (!g_adapter || !g_adapter.IsLowEnergySupported()) {
      g_adapter = nullptr;
      return "missing";
    }
    g_radio = Wait(g_adapter.GetRadioAsync());
    g_radio_changed = g_radio.StateChanged([](const auto& radio, const auto&) {
      bool on = radio.State() == radios::RadioState::On;
      g_near.Add([on] {
        std::string s = "off";
        if (on) {
          try {
            s = Begin();
          } catch (...) {
          }
        }
        OnMain([s] { g_events.state(s); });
      });
    });
  }
  if (g_radio.State() != radios::RadioState::On) return "off";
  if (!g_watcher) {
    g_watcher = adv::BluetoothLEAdvertisementWatcher();
    g_watcher.ScanningMode(adv::BluetoothLEScanningMode::Passive);
    g_watcher.AdvertisementFilter().Advertisement().ServiceUuids().Append(kService);
    g_watcher.Received(Heard);
  }
  if (g_watcher.Status() != adv::BluetoothLEAdvertisementWatcherStatus::Started) g_watcher.Start();
  if (g_visible && !g_provider && g_adapter.IsPeripheralRoleSupported()) {
    auto made = Wait(gatt::GattServiceProvider::CreateAsync(kService));
    if (made.Error() == bt::BluetoothError::Success) {
      auto service = made.ServiceProvider().Service();
      gatt::GattLocalCharacteristicParameters in, out;
      in.CharacteristicProperties(gatt::GattCharacteristicProperties::Write);
      in.WriteProtectionLevel(gatt::GattProtectionLevel::Plain);
      out.CharacteristicProperties(gatt::GattCharacteristicProperties::Read);
      out.ReadProtectionLevel(gatt::GattProtectionLevel::Plain);
      auto c = Wait(service.CreateCharacteristicAsync(kCall, in));
      auto a = Wait(service.CreateCharacteristicAsync(kAnswer, out));
      if (c.Error() == bt::BluetoothError::Success && a.Error() == bt::BluetoothError::Success) {
        c.Characteristic().WriteRequested(Written);
        a.Characteristic().ReadRequested(Read);
        g_provider = made.ServiceProvider();
      }
    }
  }
  if (g_provider && g_provider.AdvertisementStatus() != gatt::GattServiceProviderAdvertisementStatus::Started) {
    gatt::GattServiceProviderAdvertisingParameters p;
    p.IsConnectable(true);
    p.IsDiscoverable(true);
    g_provider.StartAdvertising(p);
  }
  return "on";
}

void End() {
  if (g_watcher) g_watcher.Stop();
  g_watcher = nullptr;
  if (g_provider) g_provider.StopAdvertising();
  g_provider = nullptr;
  if (g_radio) g_radio.StateChanged(g_radio_changed);
  g_radio = nullptr;
  g_adapter = nullptr;
}

// ---- messages to others

struct Line {
  std::string who;
  bt::BluetoothLEDevice device{nullptr};
  gatt::GattDeviceService service{nullptr};
  gatt::GattSession session{nullptr};
  gatt::GattCharacteristic call{nullptr}, answer{nullptr};
  ~Line() {
    try {
      if (session) session.Close();
      if (service) service.Close();
      if (device) device.Close();
    } catch (...) {
    }
  }
};
std::unique_ptr<Line> g_line;
std::atomic<int> g_calls{0};

Line& Dial(const std::string& who) {
  if (g_line && g_line->who == who && g_line->device.ConnectionStatus() == bt::BluetoothConnectionStatus::Connected) return *g_line;
  g_line = nullptr;
  auto l = std::make_unique<Line>();
  l->who = who;
  auto colon = who.find(':');
  if (colon == std::string::npos) throw Failure{"Unknown device"};
  l->device = Wait(bt::BluetoothLEDevice::FromBluetoothAddressAsync(
      std::stoull(who.substr(0, colon)), static_cast<bt::BluetoothAddressType>(std::stoi(who.substr(colon + 1)))));
  if (!l->device) throw Failure{"The device is no longer near"};
  auto found = Wait(l->device.GetGattServicesForUuidAsync(kService, bt::BluetoothCacheMode::Uncached), 12s);
  if (found.Status() != gatt::GattCommunicationStatus::Success || found.Services().Size() == 0) throw Failure{"The device cannot be reached"};
  l->service = found.Services().GetAt(0);
  l->session = l->service.Session();
  l->session.MaintainConnection(true);
  auto pick = [&](const winrt::guid& id) {
    auto r = Wait(l->service.GetCharacteristicsForUuidAsync(id, bt::BluetoothCacheMode::Uncached));
    if (r.Status() != gatt::GattCommunicationStatus::Success || r.Characteristics().Size() == 0) throw Failure{"Not a CloudShare device"};
    return r.Characteristics().GetAt(0);
  };
  l->call = pick(kCall);
  l->answer = pick(kAnswer);
  g_line = std::move(l);
  return *g_line;
}

Bytes Say(Line& l, const Bytes& data) {
  size_t size = std::max<int>(l.session.MaxPduSize(), 23) - 4;
  size_t at = 0;
  do {
    size_t n = std::min(size, data.size() - at);
    Bytes piece{static_cast<uint8_t>((at == 0 ? 1 : 0) | (at + n == data.size() ? 2 : 0))};
    piece.insert(piece.end(), data.begin() + at, data.begin() + at + n);
    auto s = Wait(l.call.WriteValueAsync(ToBuffer(piece.data(), piece.size()), gatt::GattWriteOption::WriteWithResponse));
    if (s != gatt::GattCommunicationStatus::Success) throw Failure{"The device refused the message"};
    at += n;
  } while (at < data.size());
  for (int i = 0; i < 50 && !g_leaving; i++) {
    auto r = Wait(l.answer.ReadValueAsync(bt::BluetoothCacheMode::Uncached));
    if (r.Status() != gatt::GattCommunicationStatus::Success) break;
    auto b = ToBytes(r.Value());
    if (!b.empty()) return b;
    std::this_thread::sleep_for(100ms);
  }
  throw Failure{"The device gave no answer"};
}

// ---- temporary Wi-Fi: opening one

wfd::WiFiDirectAdvertisementPublisher g_publisher{nullptr};
wfd::WiFiDirectConnectionListener g_listener{nullptr};
std::mutex g_guests_lock;
std::vector<wfd::WiFiDirectDevice> g_guests;

std::wstring RandomText(size_t n) {
  // Without letters that are easily mistaken for each other.
  static const wchar_t set[] = L"abcdefghjkmnpqrstuvwxyz23456789AB";
  std::vector<unsigned char> r(n);
  if (BCryptGenRandom(nullptr, r.data(), static_cast<ULONG>(n), BCRYPT_USE_SYSTEM_PREFERRED_RNG) != 0) throw Failure{"No random numbers"};
  std::wstring s;
  for (auto b : r) s += set[b & 31];
  return s;
}

bool Host(std::string& ssid, std::string& pass) {
  std::wstring name = L"DIRECT-IngUn-" + RandomText(6), key = RandomText(20);
  g_publisher = wfd::WiFiDirectAdvertisementPublisher();
  auto ad = g_publisher.Advertisement();
  ad.IsAutonomousGroupOwnerEnabled(true);
  ad.ListenStateDiscoverability(wfd::WiFiDirectAdvertisementListenStateDiscoverability::Normal);
  auto legacy = ad.LegacySettings();
  legacy.IsEnabled(true);
  legacy.Ssid(name);
  winrt::Windows::Security::Credentials::PasswordCredential c;
  c.Password(key);
  legacy.Passphrase(c);
  g_listener = wfd::WiFiDirectConnectionListener();
  // Whoever knows the password may join; taking the device up is what lets it in.
  g_listener.ConnectionRequested([](const auto&, const wfd::WiFiDirectConnectionRequestedEventArgs& args) {
    try {
      auto device = wfd::WiFiDirectDevice::FromIdAsync(args.GetConnectionRequest().DeviceInformation().Id()).get();
      std::lock_guard<std::mutex> l(g_guests_lock);
      if (device) g_guests.push_back(device);
    } catch (...) {
    }
  });
  g_publisher.Start();
  for (int i = 0; i < 100 && !g_leaving; i++) {
    auto s = g_publisher.Status();
    if (s == wfd::WiFiDirectAdvertisementPublisherStatus::Started) {
      ssid = winrt::to_string(name);
      pass = winrt::to_string(key);
      return true;
    }
    if (s == wfd::WiFiDirectAdvertisementPublisherStatus::Aborted) break;
    std::this_thread::sleep_for(100ms);
  }
  return false;
}

// ---- temporary Wi-Fi: joining one

HANDLE g_wlan = nullptr;
GUID g_card{};
std::wstring g_profile;
std::mutex g_joined_lock;
std::condition_variable g_joined_wake;
int g_joined = 0;  // 1 connected, -1 failed

void WINAPI WlanNews(PWLAN_NOTIFICATION_DATA d, PVOID) {
  if (!d || d->NotificationSource != WLAN_NOTIFICATION_SOURCE_ACM || !d->pData) return;
  if (d->NotificationCode != wlan_notification_acm_connection_complete && d->NotificationCode != wlan_notification_acm_connection_attempt_fail) return;
  auto* c = static_cast<WLAN_CONNECTION_NOTIFICATION_DATA*>(d->pData);
  std::lock_guard<std::mutex> l(g_joined_lock);
  if (g_profile != c->strProfileName) return;
  g_joined = d->NotificationCode == wlan_notification_acm_connection_complete && c->wlanReasonCode == WLAN_REASON_CODE_SUCCESS ? 1 : -1;
  g_joined_wake.notify_all();
}

std::wstring Escape(const std::wstring& s) {
  std::wstring o;
  for (wchar_t c : s) {
    if (c == L'&') o += L"&amp;";
    else if (c == L'<') o += L"&lt;";
    else if (c == L'>') o += L"&gt;";
    else o += c;
  }
  return o;
}

bool Join(const std::string& ssid, const std::string& pass) {
  DWORD version = 0;
  if (WlanOpenHandle(2, nullptr, &version, &g_wlan) != ERROR_SUCCESS) {
    g_wlan = nullptr;
    return false;
  }
  WlanRegisterNotification(g_wlan, WLAN_NOTIFICATION_SOURCE_ACM, TRUE, WlanNews, nullptr, nullptr, nullptr);
  PWLAN_INTERFACE_INFO_LIST cards = nullptr;
  if (WlanEnumInterfaces(g_wlan, nullptr, &cards) != ERROR_SUCCESS || !cards) return false;
  bool any = cards->dwNumberOfItems > 0;
  if (any) g_card = cards->InterfaceInfo[0].InterfaceGuid;
  WlanFreeMemory(cards);
  if (!any) return false;

  std::wstring name(winrt::to_hstring(ssid)), key(winrt::to_hstring(pass));
  {
    std::lock_guard<std::mutex> l(g_joined_lock);
    g_profile = name;
  }
  std::wstring xml =
      L"<?xml version=\"1.0\"?><WLANProfile xmlns=\"http://www.microsoft.com/networking/WLAN/profile/v1\"><name>" + Escape(name) +
      L"</name><SSIDConfig><SSID><name>" + Escape(name) +
      L"</name></SSID></SSIDConfig><connectionType>ESS</connectionType><connectionMode>manual</connectionMode><MSM><security>"
      L"<authEncryption><authentication>WPA2PSK</authentication><encryption>AES</encryption><useOneX>false</useOneX></authEncryption>"
      L"<sharedKey><keyType>passPhrase</keyType><protected>false</protected><keyMaterial>" +
      Escape(key) + L"</keyMaterial></sharedKey></security></MSM></WLANProfile>";
  DWORD reason = 0;
  if (WlanSetProfile(g_wlan, &g_card, WLAN_PROFILE_USER, xml.c_str(), nullptr, TRUE, nullptr, &reason) != ERROR_SUCCESS) return false;

  WLAN_CONNECTION_PARAMETERS p{};
  p.wlanConnectionMode = wlan_connection_mode_profile;
  p.strProfile = name.c_str();
  p.dot11BssType = dot11_BSS_type_infrastructure;
  // The new network takes a few seconds to be noticed.
  for (int i = 0; i < 6 && !g_leaving; i++) {
    WlanScan(g_wlan, &g_card, nullptr, nullptr, nullptr);
    std::this_thread::sleep_for(i == 0 ? 1500ms : 3000ms);
    {
      std::lock_guard<std::mutex> l(g_joined_lock);
      g_joined = 0;
    }
    if (WlanConnect(g_wlan, &g_card, &p, nullptr) != ERROR_SUCCESS) continue;
    std::unique_lock<std::mutex> l(g_joined_lock);
    g_joined_wake.wait_for(l, 8s, [] { return g_joined != 0; });
    if (g_joined == 1) return true;
  }
  return false;
}

void Leave() {
  {
    std::lock_guard<std::mutex> l(g_guests_lock);
    for (auto& d : g_guests) d.Close();
    g_guests.clear();
  }
  if (g_publisher) g_publisher.Stop();
  g_publisher = nullptr;
  g_listener = nullptr;
  if (g_wlan) {
    // Forgetting the network ends the connection, and Windows then returns
    // to the one it was on.
    if (!g_profile.empty()) WlanDeleteProfile(g_wlan, &g_card, g_profile.c_str(), nullptr);
    WlanCloseHandle(g_wlan, nullptr);
    g_wlan = nullptr;
    std::lock_guard<std::mutex> l(g_joined_lock);
    g_profile.clear();
  }
}

}  // namespace

void RadioInit(RadioEvents events) {
  g_events = std::move(events);
  WNDCLASSW c{};
  c.lpfnWndProc = PostProc;
  c.hInstance = GetModuleHandle(nullptr);
  c.lpszClassName = L"IngUnRadio";
  RegisterClassW(&c);
  g_post = CreateWindowW(c.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, c.hInstance, nullptr);
}

void RadioClose() {
  g_leaving = true;
  RadioStop();
  g_talk.Finish();
  g_near.Finish();
  g_wifi.Finish();
  DestroyWindow(g_post);
  g_post = nullptr;
  g_events = {};
}

void RadioStart(bool visible, std::function<void(std::string)> done) {
  g_near.Add([visible, done] {
    std::string s = "missing";
    g_visible = visible;
    try {
      s = Begin();
    } catch (const winrt::hresult_access_denied&) {
      s = "denied";
    } catch (...) {
    }
    OnMain([done, s] { done(s); });
  });
}

void RadioStop() {
  g_near.Add([] { End(); });
  g_talk.Add([] { g_line = nullptr; });
  g_wifi.Add([] { Leave(); });
}

void RadioCall(std::string radio, Bytes data, std::function<void(bool, Bytes, std::string)> done) {
  int mine = ++g_calls;
  g_talk.Add([radio, data, done, mine] {
    std::string why = "Bluetooth failed";
    for (int i = 0; i < 2 && !g_leaving; i++) {
      try {
        auto r = Say(Dial(radio), data);
        OnMain([done, r] { done(true, r, ""); });
        // Questions come in rows, so the link stays up for a little while.
        std::thread([mine] {
          std::this_thread::sleep_for(6s);
          if (g_calls == mine && !g_leaving) g_talk.Add([mine] { if (g_calls == mine) g_line = nullptr; });
        }).detach();
        return;
      } catch (const Failure& f) {
        why = f.why;
      } catch (const winrt::hresult_error& e) {
        why = winrt::to_string(e.message());
      } catch (...) {
      }
      g_line = nullptr;
    }
    OnMain([done, why] { done(false, {}, why); });
  });
}

void RadioHost(std::function<void(bool, std::string, std::string)> done) {
  g_wifi.Add([done] {
    std::string ssid, pass;
    bool ok = false;
    try {
      Leave();
      ok = Host(ssid, pass);
      if (!ok) Leave();
    } catch (...) {
    }
    OnMain([done, ok, ssid, pass] { done(ok, ssid, pass); });
  });
}

void RadioJoin(std::string ssid, std::string pass, std::function<void(bool)> done) {
  g_wifi.Add([ssid, pass, done] {
    bool ok = false;
    try {
      Leave();
      ok = Join(ssid, pass);
      if (!ok) Leave();
    } catch (...) {
    }
    OnMain([done, ok] { done(ok); });
  });
}

void RadioLeave() {
  g_wifi.Add([] { Leave(); });
}
