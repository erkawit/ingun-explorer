# The same with Qt, which LINE and many others are made with.
import os, sys
from PySide6.QtCore import QTimer
from PySide6.QtWidgets import QApplication, QFileDialog, QMainWindow
kind, out = sys.argv[1:]
app = QApplication([])
w = QMainWindow()
w.setWindowTitle("Client")
w.resize(1000, 600)
w.show()


def ask():
    d = "C:/Demo/Pick"
    if kind == "folder":
        r = QFileDialog.getExistingDirectory(w, "Folder please", d)
    elif kind == "save":
        r = QFileDialog.getSaveFileName(w, "Save please", d + "/new", "Text (*.txt);;All (*)")[0]
    else:
        r = "|".join(QFileDialog.getOpenFileNames(w, "Open please", d, "Text (*.txt);;All (*)")[0])
    with open(out + ".part", "w", encoding="utf-8") as f:
        f.write(r)
    os.replace(out + ".part", out)
    app.quit()


QTimer.singleShot(500, ask)
app.exec()
