CXX      ?= g++
PKG_LIBS  = pixman-1 libdrm hyprland pangocairo libinput libudev wayland-server xkbcommon
CXXFLAGS ?= -O2 -g
LDFLAGS  ?=

all: clarity-wm.so

clarity-wm.so: main.cpp globals.hpp
	$(CXX) -shared -fPIC --no-gnu-unique -std=c++23 `pkg-config --cflags $(PKG_LIBS)` $(CXXFLAGS) main.cpp -o clarity-wm.so $(LDFLAGS)

clean:
	rm -f ./clarity-wm.so

.PHONY: all clean
