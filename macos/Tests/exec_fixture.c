#include <unistd.h>
#include <stdlib.h>
// Same PID, same executable, same process start time, different exec incarnation.
int main(int argc, char **argv) {
    char ready = argc > 1 ? 'A' : 'B';
    if (write(STDOUT_FILENO, &ready, 1) != 1) return 1;
    char input;
    if (read(STDIN_FILENO, &input, 1) != 1) return 1;
    if (argc == 1) execl(argv[0], argv[0], "after", (char *)0);
    return 0;
}
