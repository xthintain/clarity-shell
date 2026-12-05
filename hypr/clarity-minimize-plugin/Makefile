CXXFLAGS ?= -O2 -g
PKG_CFLAGS := $(shell pkg-config --cflags pixman-1 libdrm hyprland pangocairo libinput libudev wayland-server xkbcommon)

.PHONY: all clean

all: clarity-minimize.so

clarity-minimize.so: main.cpp globals.hpp
	$(CXX) -shared -fPIC --no-gnu-unique -std=c++23 $(PKG_CFLAGS) $(CXXFLAGS) main.cpp -o $@ $(LDFLAGS)

clean:
	rm -f ./clarity-minimize.so
