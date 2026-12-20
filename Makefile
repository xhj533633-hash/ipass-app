THEOS_DEVICE_IP = localhost
ARCHS = arm64
TARGET = iphone:clang:16.5:14.0

include $(THEOS)/makefiles/common.mk

APPLICATION_NAME = iPass

iPass_FILES = main.m AppDelegate.m RootViewController.m
iPass_FRAMEWORKS = UIKit Foundation CoreGraphics QuartzCore
iPass_CFLAGS = -fobjc-arc

include $(THEOS_MAKE_PATH)/application.mk
