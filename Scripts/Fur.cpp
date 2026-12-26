// Standalone texture generator. Build with a C++17 compiler and Cairo 1.x.
#include <random>
#include <cmath>
#include <algorithm>
extern "C" {
void *cairo_image_surface_create(int,int,int);
void *cairo_create(void *);
void cairo_set_source_rgba(void *,double,double,double,double);
void cairo_set_line_width(void *, double);
void cairo_move_to(void *,double,double);
void cairo_line_to(void *,double,double);
void cairo_stroke(void *);
int cairo_surface_write_to_png(void *,const char *);
}
int main() {
    std::mt19937 rng(1337);
    auto u = [&] {return rng()/4294967296.;};
    auto canvas=cairo_image_surface_create(0,960,960);
    auto c=cairo_create(canvas);
    // Back to front by depth, with fibers following the projected surface normal.
    for (int i=0; i<365000; ++i) {
        double z=double(i)/365000, phi=u()*6.28318530718;
        double r=sqrt(1-z*z), x=r*cos(phi), y=r*sin(phi);
        double px=480+409*x, py=480+409*y;
        double luminance=std::clamp(.35+.42*z-.36*y-.1*x +.27*(u()-.5),.08,1.);
        double dx= (34+u()*30)*x+10*(u()-.5)+3*sin(33*y);
        double dy= (36+u()*27)*y+10*(u()-.5)+6;
        double curl=u()*6.28;
        for(int k=0;k<5;k++){
            double light=luminance*(.61+k*.105)+u()*.085;
            cairo_set_source_rgba(c,.69*light,.92*light,.84*light,.95);
            cairo_set_line_width(c,1.6-.22*k);
            cairo_move_to(c,px,py);
            px+=dx/5+1.6*cos(curl+k)+3*(u()-.5);
            py+=dy/5+1.6*sin(curl+k)+3*(u()-.5);
            cairo_line_to(c,px,py);
            cairo_stroke(c);
        }
    }
    return cairo_surface_write_to_png(canvas,"Fur.png");
}
