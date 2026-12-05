PLUGIN_NAME = clarity-wm.so
CXX        ?= g++

SRCS = \
	src/main.cpp \
	src/wm_core.cpp \
	src/geom_memory.cpp \
	src/snap.cpp \
	src/titlebar.cpp \
	src/xwayland_drag.cpp \
	src/ipc.cpp

OBJS = $(SRCS:.cpp=.o)

PKG_DEPS = pixman-1 libdrm hyprland pangocairo libinput libudev wayland-server xkbcommon
CXXFLAGS += -shared -fPIC --no-gnu-unique -std=c++23 -O2 -g -Wall -Wextra -Wno-unused-parameter -Wno-missing-field-initializers -Isrc
CXXFLAGS += $(shell pkg-config --cflags $(PKG_DEPS))

all: $(PLUGIN_NAME)

$(PLUGIN_NAME): $(OBJS)
	$(CXX) -shared -fPIC --no-gnu-unique $(OBJS) -o $@

src/%.o: src/%.cpp src/compat.hpp src/state.hpp
	$(CXX) $(CXXFLAGS) -c $< -o $@

clean:
	rm -f ./$(PLUGIN_NAME) $(OBJS)

.PHONY: all clean
