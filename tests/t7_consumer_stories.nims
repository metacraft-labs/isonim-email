# The fixture consumer's sources (tests/consumer/src), on the search
# path the way a consumer's story driver build adds them
# (`--driver-path`, tools/capture/story_driver.ts).
switch("path", thisDir() & "/consumer/src")
