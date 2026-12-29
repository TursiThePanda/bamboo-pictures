#pragma once
#include <QImage>
#include <QString>

struct Picture;
class QFile;

// Picture files are read in another process: this program, started once more with "--decode". It gets files that are already open,
// has as few rights as the system allows (see lockDown), and gives back a size, a date, or pixels. A file that breaks it does not
// take the window with it: the process is started again, and what was being read is tried once more, each file alone.
namespace Decoder {
void use(const QString &program); // empty: files are read in this process, for the core tests
void stop();                      // before the program ends
bool on();

enum Answer { NotAsked, Broke, Read }; // NotAsked: nobody could be asked, which says nothing about the file
Answer info(QFile &file, Picture &p);
QImage image(QFile &file, const QString &name, int pixels, QString *error);

// The other side. Does not return before the program that started it ends.
int serve(int argc, char **argv);
}
