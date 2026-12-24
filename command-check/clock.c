#include <libproc.h>
#include <mach/mach.h>
#include <pthread.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <sys/proc_info.h>
#include <time.h>
#include <unistd.h>

static volatile sig_atomic_t over;
static void end(int number) { (void)number; over = 1; }

static const char *wanted = "CVDisplayLink";

static int each(task_t task, int stop, int quiet) {
  thread_act_array_t threads;
  mach_msg_type_number_t count;
  if (task_threads(task, &threads, &count)) return 0;
  int hit = 0;
  for (unsigned i = 0; i < count; i++) {
    thread_extended_info_data_t info;
    mach_msg_type_number_t size = THREAD_EXTENDED_INFO_COUNT;
    if (thread_info(threads[i], THREAD_EXTENDED_INFO, (thread_info_t)&info, &size)) continue;
    if (!strstr(info.pth_name, wanted)) continue;
    kern_return_t done = stop ? thread_suspend(threads[i]) : thread_resume(threads[i]);
    if (!quiet) printf("%s %s: %s\n", stop ? "stop" : "start", info.pth_name, mach_error_string(done));
    hit++;
  }
  if (!quiet) printf("%u threads, %d matching\n", count, hit);
  return hit;
}

int main(int argc, char **argv) {
  if (argc < 3) return 2;
  if (getenv("THREAD")) wanted = getenv("THREAD");
  task_t task;
  kern_return_t got = task_for_pid(mach_task_self(), atoi(argv[2]), &task);
  if (got) { printf("task_for_pid: %s\n", mach_error_string(got)); return 1; }
  if (strcmp(argv[1], "pulse")) return each(task, !strcmp(argv[1], "stop"), 0) ? 0 : 3;
  if (argc != 6) return 2;
  signal(SIGTERM, end);
  time_t last = time(NULL) + atoi(argv[5]);
  while (!over && time(NULL) < last) {
    each(task, 1, 1);
    usleep((useconds_t)atoi(argv[4]) * 1000);
    each(task, 0, 1);
    usleep((useconds_t)atoi(argv[3]) * 1000);
  }
  return 0;
}
