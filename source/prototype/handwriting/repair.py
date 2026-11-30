"""Input-side pen path repair. The C template library is read verbatim."""

from build import angle_distance, direction


def span(dx, dy):
    return max(abs(dx), abs(dy))


def vector(path):
    x, y = path[0]
    xx, yy = path[-1]
    return xx - x, yy - y


def corners(path, tolerance):
    ends = [0]
    pending = [(0, len(path) - 1)]
    while pending:
        start, stop = pending.pop()
        x, y = path[start]
        dx, dy = path[stop][0] - x, path[stop][1] - y
        chord = span(dx, dy) + min(abs(dx), abs(dy)) // 2
        worst, at = tolerance * max(1, chord), None
        for i in range(start + 1, stop):
            px, py = path[i][0] - x, path[i][1] - y
            distance = abs(dx * py - dy * px) if chord else span(px, py)
            if distance > worst:
                worst, at = distance, i
        if at is None:
            ends.append(stop)
        else:
            pending.append((at, stop))
            pending.append((start, at))
    return ends


def separate(path, tolerance, min_leg, short_link):
    if len(path) < 3:
        return [path]
    turns = corners(path, tolerance)
    start = 0
    pieces = []
    for u, v, w in zip(turns, turns[1:], turns[2:]):
        a = vector([path[u], path[v]])
        b = vector([path[v], path[w]])
        if (min(span(*a), span(*b)) >= min_leg and
                angle_distance(direction(*a), direction(*b)) >= 2):
            pieces.append(path[start:v+1])
            start = v
    if not pieces:
        return [path]
    pieces.append(path[start:])
    keep = [piece for piece in pieces if not (
        span(*vector(piece)) < short_link and 5 <= direction(*vector(piece)) <= 7
    )]
    return keep or pieces


def joins(left, right, gap):
    a, b = vector(left), vector(right)
    dx, dy = right[0][0] - left[-1][0], right[0][1] - left[-1][1]
    return (span(dx, dy) <= gap and min(span(*a), span(*b)) >= 2*gap and
            angle_distance(direction(*a), direction(*b)) <= 1)


def repaired_strokes(strokes):
    xs, ys = zip(*(point for stroke in strokes for point in stroke))
    extent = max(max(xs) - min(xs), max(ys) - min(ys), 1)
    tolerance = max(1, (2*extent+45)//91)
    min_leg = max(2, (3*extent+45)//91)
    short_link = max(4, (17*extent+45)//91)
    output = []
    last_unsplit = False
    for stroke in strokes:
        pieces = separate(stroke, tolerance, min_leg, short_link)
        unsplit = len(pieces) == 1 and pieces[0] is stroke
        if last_unsplit and unsplit and joins(output[-1], stroke, min_leg):
            output[-1] = output[-1] + stroke
        else:
            output.extend(pieces)
        last_unsplit = unsplit
    return output if len(output) <= 40 and output != strokes else None
