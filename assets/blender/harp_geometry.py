"""Common geometry for the GLB, hand targets and pixel-filtered concert strings."""
from math import pi, sin, cos, tau


def neck(t):
    return -.522 + t*1.12, 1.819 - .229*t + .077*sin(2.14*pi*t+.12) + .05*cos(tau*t)


def harp_strings():
    for i in range(44):
        x, y = neck(.114+i*.0179)
        yield dict(midi=24+12*(i//7)+(0,2,4,5,7,9,11)[i % 7],
                   x=x, bottom=.363+(x+.392)*1.485, top=y-.013,
                   z0=.024, z1=.069, radius=.0031-.00058*i/43,
                   finish=("Ruby","Gut","Gut","Indigo","Gut","Gut","Gut")[i%7])
