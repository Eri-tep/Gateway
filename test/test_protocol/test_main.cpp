#include <unity.h>

extern void run_fcu_engine_tests();
extern void run_wallpad_parser_tests();
extern void run_autoprobing_tests();

void setUp() {}
void tearDown() {}

int main(int, char **) {
  UNITY_BEGIN();
  run_fcu_engine_tests();
  run_wallpad_parser_tests();
  run_autoprobing_tests();
  return UNITY_END();
}
