#ifndef RUNNER_RADIO_H_
#define RUNNER_RADIO_H_

#include <cstdint>
#include <functional>
#include <string>
#include <vector>

// The Windows half of lib/core/radio.dart: finds CloudShare devices with
// Bluetooth, carries short messages to them and opens or joins a temporary
// Wi-Fi network. Call from the main thread only; every callback comes back
// on it.

struct RadioEvents {
  std::function<void(std::string radio)> seen;
  std::function<void(std::string state)> state;
  std::function<void(std::vector<uint8_t> data, std::function<void(std::vector<uint8_t>)> answer)> call;
};

void RadioInit(RadioEvents events);
void RadioClose();

// Answers "on", "off", "denied" or "missing".
void RadioStart(bool visible, std::function<void(std::string)> done);
void RadioStop();
void RadioCall(std::string radio, std::vector<uint8_t> data, std::function<void(bool ok, std::vector<uint8_t> answer, std::string why)> done);
void RadioHost(std::function<void(bool ok, std::string ssid, std::string pass)> done);
void RadioJoin(std::string ssid, std::string pass, std::function<void(bool ok)> done);
void RadioLeave();

#endif  // RUNNER_RADIO_H_
