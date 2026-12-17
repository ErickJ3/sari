#include <stdio.h>
#include <stdlib.h>

#define MODULUS 1000003

typedef struct {
  long (*area)(const void *shape);
  long (*stretch)(long i, const void *shape);
} Shape;

typedef struct {
  long side;
} Square;

typedef struct {
  long width, height;
} Rectangle;

typedef struct {
  long radius;
} Circle;

static long square_area(const void *shape) {
  const Square *s = shape;
  return s->side * s->side;
}

static long square_stretch(long i, const void *shape) {
  const Square *s = shape;
  return i * s->side;
}

static long rectangle_area(const void *shape) {
  const Rectangle *r = shape;
  return r->width * r->height;
}

static long rectangle_stretch(long i, const void *shape) {
  const Rectangle *r = shape;
  return i * r->width + r->height;
}

static long circle_area(const void *shape) {
  const Circle *c = shape;
  return 3 * c->radius * c->radius;
}

static long circle_stretch(long i, const void *shape) {
  const Circle *c = shape;
  return 6 * i * c->radius;
}

static const Shape square_shape = {square_area, square_stretch};
static const Shape rectangle_shape = {rectangle_area, rectangle_stretch};
static const Shape circle_shape = {circle_area, circle_stretch};

static long visit(const Shape *dict, const void *shape, long i, long total) {
  return (total + dict->area(shape) + dict->stretch(i, shape)) % MODULUS;
}

int main(int argc, char **argv) {
  if (argc != 2) {
    puts("usage: dispatch SIZE");
    return 1;
  }
  long n = atol(argv[1]);
  Square square = {7};
  Rectangle rectangle = {3, 5};
  Circle circle = {4};
  long total = 0;
  for (long i = n; i > 0; i--) {
    total = visit(&square_shape, &square, i, total);
    total = visit(&rectangle_shape, &rectangle, i, total);
    total = visit(&circle_shape, &circle, i, total);
  }
  printf("%ld\n", total);
  return 0;
}
