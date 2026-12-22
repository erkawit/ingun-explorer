#ifndef RUNNER_PDF_H_
#define RUNNER_PDF_H_

#include <cstdint>
#include <string>
#include <vector>

// Pages of a PDF for the preview, drawn by Windows itself. Both wait for the
// answer, so call them from a thread of their own. A file that cannot be read,
// or has a password, gives an empty answer.

// Width and height of every page, one after the other, in points.
std::vector<double> PdfPages(const std::wstring& path);

// A page as a PNG picture, `width` pixels wide.
std::vector<uint8_t> PdfPage(const std::wstring& path, int page, int width);

#endif  // RUNNER_PDF_H_
