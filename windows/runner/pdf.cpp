#include "pdf.h"

#include <unknwn.h>
#include <windows.h>
#include <shcore.h>

#include <winrt/Windows.Data.Pdf.h>
#include <winrt/Windows.Foundation.h>
#include <winrt/Windows.Storage.Streams.h>

#include <algorithm>
#include <cmath>

using namespace winrt::Windows::Data::Pdf;
using namespace winrt::Windows::Storage::Streams;

namespace {

constexpr double kMostPixels = 16'000'000;

struct Apartment {
  Apartment() { winrt::init_apartment(); }
  ~Apartment() { winrt::uninit_apartment(); }
};

PdfDocument Open(const std::wstring& path) {
  IRandomAccessStream file{nullptr};
  winrt::check_hresult(CreateRandomAccessStreamOnFile(
      path.c_str(), GENERIC_READ, winrt::guid_of<IRandomAccessStream>(), winrt::put_abi(file)));
  return PdfDocument::LoadFromStreamAsync(file).get();
}

}  // namespace

std::vector<double> PdfPages(const std::wstring& path) {
  std::vector<double> out;
  try {
    Apartment apartment;
    auto pdf = Open(path);
    for (uint32_t i = 0; i < pdf.PageCount(); i++) {
      // Windows counts 96 to the inch, a point is 1/72.
      auto size = pdf.GetPage(i).Size();
      out.push_back(size.Width * 0.75);
      out.push_back(size.Height * 0.75);
    }
  } catch (const winrt::hresult_error&) {
    out.clear();
  }
  return out;
}

std::vector<uint8_t> PdfPage(const std::wstring& path, int index, int width) {
  std::vector<uint8_t> out;
  try {
    Apartment apartment;
    auto page = Open(path).GetPage(static_cast<uint32_t>(index));
    auto size = page.Size();
    double w = width, h = w * size.Height / size.Width;
    if (w * h > kMostPixels) {
      double less = std::sqrt(kMostPixels / (w * h));
      w *= less;
      h *= less;
    }
    PdfPageRenderOptions options;
    options.DestinationWidth(static_cast<uint32_t>((std::max)(1.0, w)));
    options.DestinationHeight(static_cast<uint32_t>((std::max)(1.0, h)));
    InMemoryRandomAccessStream picture;
    page.RenderToStreamAsync(picture, options).get();
    auto length = static_cast<uint32_t>(picture.Size());
    DataReader reader(picture.GetInputStreamAt(0));
    reader.LoadAsync(length).get();
    out.resize(length);
    reader.ReadBytes(out);
  } catch (const winrt::hresult_error&) {
    out.clear();
  }
  return out;
}
