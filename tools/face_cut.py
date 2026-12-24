"""Cuts the face out of a picture at twice its size, or puts a redrawn one back with a soft edge."""
import sys, cv2, numpy as np
if sys.argv[1] == "cut":
    img = cv2.imread(sys.argv[2]); g = cv2.cvtColor(img, cv2.COLOR_BGR2GRAY); h, w = g.shape
    d = cv2.CascadeClassifier(cv2.data.haarcascades + "haarcascade_frontalface_default.xml")
    f = max(d.detectMultiScale(g, 1.05, 5, minSize=(50, 50)), key=lambda r: r[2])
    side = int(min(w, h, f[2] * 1.7)); x = int(min(max(0, f[0] + f[2] / 2 - side / 2), w - side)); y = int(min(max(0, f[1] + f[3] / 2 - side * 0.55), h - side))
    print("face", f, "cut", x, y, side)
    cv2.imwrite(sys.argv[3], cv2.resize(img[y:y+side, x:x+side], (512, 512), interpolation=cv2.INTER_CUBIC)); open(sys.argv[4], "w").write(f"{x} {y} {side}")
else:
    img = cv2.imread(sys.argv[2]).astype(np.float32); x, y, side = map(int, open(sys.argv[4]).read().split())
    new = cv2.resize(cv2.imread(sys.argv[3]), (side, side), interpolation=cv2.INTER_AREA).astype(np.float32)
    m = np.zeros((side, side), np.float32); cv2.ellipse(m, (side // 2, int(side * .5)), (int(side * .38), int(side * .42)), 0, 0, 360, 1, -1)
    m = cv2.GaussianBlur(m, (0, 0), side * .05)[..., None]
    img[y:y+side, x:x+side] = img[y:y+side, x:x+side] * (1 - m) + new * m
    cv2.imwrite(sys.argv[5], img)
