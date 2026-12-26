// Offline texture baker. Run from the repository root:
// c++ -O3 -std=c++17 Scripts/Marble.cpp -o /tmp/marble
// /tmp/marble | magick -size 1920x1120 -depth 8 rgba:- Resona/Jade.png
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdio>
using namespace std;
static double sat(double x) { return clamp(x,0.,1.); }
static double hash(int x,int y) {
    uint32_t s=uint32_t(x)*663608941u+uint32_t(y)*2286830191u;
    s=(s^(s>>16))*0x7feb352d; s=(s^(s>>15))*0x846ca68b;
    return double(s^(s>>16))/4294967296.;
}
static double pits(double x,double y) {
    int u=floor(x),v=floor(y);
    double r=2;
    for(int i=u-1;i<=u+1;i++) for(int j=v-1;j<=v+1;j++) {
        double a=x-i-0.5-0.76*(hash(i,j)-0.5),b=y-j-0.5-0.74*(hash(-j,i)-0.5);
        r=min(r,a*a+b*b);
    }
    return exp(-r*4.8);
}
static void writePixel(double x){ putchar(int(255*sat(x)+0.5)); }
int main() {
    for(int j=0;j<1120;j++) for(int i=0;i<1920;i++) {
        double x=(i-960.)/959.,y=(j-1030.)/1029.;
        double z=sqrt(max(0.,1-x*x-y*y));
        if(!z){fwrite("\0\0\0\0",1,4,stdout);continue;}
        double u=asin(x)*95.+2.5*sin(3*y),v=atan2(y,z)*88.;
        double h=pits(u,v),a=(pits(u+0.04,v)-h)*5.3,b=(pits(u,v+0.04)-h)*5.3;
        double g=hash(i,j),nx=x+a+(g-.5)*.12,ny=y-b*z,nz=z+b*y;
        double inv=1/sqrt(nx*nx+ny*ny+nz*nz);
        nx*=inv; ny*=inv; nz*=inv;
        double light=sat(-.24*nx-.85*ny+.46*nz);
        double spec=pow(sat(-.48*nx-.77*ny+.42*nz),18)*.94+pow(sat(.61*nx-.77*ny+.18*nz),35)*1.2;
        double rim=pow(1-z,3);
        double gold=sat((abs(x)-.32)*2.2+.35*a+.32*(1-z));
        double lum=(.16+.80*light*light)*(.70+.30*h+.19*g)*(.93-.55*sat((y+.7)*2.));
        double l=spec*(1-.54*gold)+rim*.33;
        writePixel(l+lum*(.09+.99*gold)+.025);
        writePixel(l+lum*(.53+.31*gold)+.105);
        writePixel(l+lum*(.32-.19*gold)+.081);
        writePixel(sat(z*22));
    }
}
