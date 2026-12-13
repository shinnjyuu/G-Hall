"""Ritual instruments, strike anchors and both covers. Metres, +Y up, player on +Z.
Run after build_ritual.py. Only these small product photos use Cycles.
"""
import json
import sys
from math import cos, pi, sin, tau
from pathlib import Path

import bpy

sys.dont_write_bytecode = True
sys.path.insert(0, str(Path(__file__).resolve().parent))
from build_orchestra import OUT, ball, box, g, photograph, place, rod, start, tube, turned

TAIKO = "taiko_drum_v1"
GONG = "ceremonial_gong_v1"


def publish(name, height, strikes, eye, target):
    g.finish(name, 36000)
    (OUT / (name + ".json")).write_text(json.dumps(dict(strikes=strikes)), encoding="utf8")
    g.begin()
    place(name, height)
    photograph(name, eye, target)


def setup(height):
    start(height)
    g.mat("Rosewood", "693329", rough=.66)


def taiko():
    setup(.885)
    # Cross-lapped cradle, leather pads, brass ferrules.
    for s in [-1, 1]:
        box("Walnut", 0, .054, s*.22, 1.035, .096, .114, .013)
        box("Walnut", s*.22, .102, 0, .107, .096, 1.016, .012)
        for j in [-1, 1]:
            box("Ebony", j*.443, .08, .22*s, .058, .081, .12, .005)
            box("Felt", s*.22, .155, j*.22, .117, .032, .121, .005)
            box("Bronze", s*.22, .106, j*.472, .113, .103, .031, .005)
    # Unwrap the stave along the grain instead of projecting each lathe face.
    profile = [(.17,.354),(.193,.364),(.25,.378),(.37,.41),(.51,.423),
               (.61,.421),(.755,.399),(.83,.374),(.865,.362)]
    points, faces, uv = [], [], []
    count = 72
    for y, r in profile:
        for i in range(count):
            a = tau*i/count
            points.append((r*cos(a), y, -r*sin(a)))
    for j in range(len(profile)-1):
        for i in range(count):
            k = j*count+i
            nxt = j*count+(i+1)%count
            faces.append((k,nxt,nxt+count,k+count))
            u, v = profile[j][0]/1.45, profile[j+1][0]/1.45
            uv.append([(u,i/12), (u,(i+1)/12), (v,(i+1)/12), (v,i/12)])
    g.batch("Rosewood").add(points, faces, smooth=True, uv=uv)
    for y, sign in [(.17, 1), (.885, -1)]:
        turned("Vellum", (0,y,0), [(0,.352),(.005,.365),(.015,.37),(.057,.383),(.063,.383)],
               count, (0,sign,0))
        for j in range(2):
            for i in range(54):
                a = tau*(i+.48*j)/54
                r = .375+.006*j
                ball("Iron", r*cos(a), y+sign*(.027+.021*j), r*sin(a), .0095, 7)
        turned("Ebony", (0,y+sign*.063,0), [(0,.383),(.004,.385),(.008,.385)], count, (0,sign,0))
    for s in [-1, 1]:
        for x in [-.412,.412]:
            box("Iron", x, .52, .085*s, .026, .119, .094, .013)
            ball("Gilt", x*1.046, .52, .085*s, .018, 10)
        tube("Bronze", [(s*.438,.454+.075*cos(tau*k/32),.075*sin(tau*k/32)) for k in range(33)], .011, 8)
    # Spare bachi are removed by the performer rig when the desk is staffed.
    g.section = "Parked"
    for s in [-1,1]:
        rod("Spruce", (-.274,.9,.133*s),(.284,.9,.072*s),.015,.011,14)
        rod("Felt", (-.27,.9,.133*s),(-.15,.9,.12*s),.016,n=14)
    publish(TAIKO,.885,[[-.105,0,.06],[.105,0,.06]],(1.62,-2.56,1.97),(0,0,.45))


def gong():
    setup(1.45)
    y = 1.57
    # Thick turned-over lip, recessed plate, flared boss with a flat contact patch.
    turned("Bronze", (0,y,0), [(-.085,.12),(-.118,.425),(-.144,.541),(-.169,.546),
           (-.178,.533),(-.177,.565),(-.168,.575),(-.069,.62),(-.034,.627),
           (-.015,.619),(-.012,.592),(-.014,.543),(-.032,.454),(-.025,.323),
           (-.011,.189),(.006,.14),(.021,.119),(.07,.103),(.109,.085),
           (.125,.068),(.13,.056)], 96, (0,0,1))
    for z,r in [(-.012,.596),(-.018,.568),(-.013,.542),(-.025,.344),
                (-.022,.32),(-.011,.192),(.018,.125),(.103,.091)]:
        tube("Gilt", [(r*cos(tau*k/96),y+r*sin(tau*k/96),z) for k in range(97)],.0027,5)
    for s in [-1,1]:
        x = .815*s
        box("Walnut",x,.067,0,.262,.13,.862,.018)
        box("Ebony",x,.155,0,.202,.085,.457,.008)
        turned("Rosewood",(x,0,0),[(.19,.116),(.232,.123),(.312,.084),(.36,.071),
               (.53,.063),(.585,.071),(.646,.061),(2.17,.056),(2.261,.089),
               (2.33,.065),(2.463,.112)],24)
        for h, r in [(.23,.124),(.338,.082),(.561,.072),(2.246,.089),(2.417,.104)]:
            turned("Bronze",(x,h,0),[(0,r),(.009,r+.007),(.023,r),(.029,r)],20)
        for side in [-1,1]:
            rod("Walnut",(x,.12,side*.319),(x,.535,0),.042,.03)
            tube("Felt",[(.245*s,2.475,.058*side),(.266*s,2.31,.072*side),
                         (.242*s,2.105,.035*side),(.245*s,2.084,0)],.014,10)
        # Carved scrolling brackets and gilded leaves.
        for j in range(3):
            path = []
            for i in range(29):
                u = i/28
                path.append((s*(.816+.294*u-j*.04),2.47+.14*u**3+j*.047,.011))
            tube("Walnut",path,.044,9)
            tube("Gilt",[(x1,h,z+.042) for x1,h,z in path],.006,6)
        for j in [-1,1]:
            for i in range(5):
                a = i*pi/6
                rod("Gilt",(x,2.33,j*.07),(x+.112*cos(a),2.33+.112*sin(a),j*.084),.018,.004,8)
    for h in [.405,2.49]:
        box("Rosewood",0,h,0,1.656,.144,.135,.014)
        for side in [-1,1]:
            for edge in [-1,1]:
                box("Gilt",0,h+.056*edge,side*.07,1.57,.009,.007,.002)
            tube("Bronze",[(-.77+i*.011,h+.032*sin(tau*i/14),.074*side) for i in range(141)],.007,6)
            for j in range(-5,6):
                ball("Gilt",j*.144,h,.079*side,.016,9)
    g.section = "Parked"
    rod("Walnut",(-.301,.49,.01),(.225,.556,.012),.021,.014)
    ball("Felt",.24,.556,.012,.078,18)
    turned("Bronze",(.213,.556,.012),[(0,.075),(.01,.08),(.034,.08)],20,(1,0,0))
    publish(GONG,1.45,[[-.036,.12,.13],[.036,.12,.13]],(2.98,-7.72,3.18),(0,0,1.29))


if __name__ == "__main__":
    if not bpy.app.background:
        raise RuntimeError("Background mode required")
    taiko()
    gong()
    g.begin()
    place("concert_cello_v1",.8,-.43,.27)
    place("concert_cello_v1",.8,.39,-.34)
    photograph("air_on_g_transformed",(-1.24,-2.11,1.39),(-.28,0,.695),True)
    g.begin()
    place(GONG,1.45,.40,-.29)
    place(TAIKO,.885,-.90,.3)
    photograph("neo_gamelan_ritual",(-1.83,-3.47,1.73),(-.22,0,1.28),True)
