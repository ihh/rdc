% Adds the basis function sun to daily.pl (include both).
%
% sun: sunlight on flat ground on a planet with seasons. It is one function,
% not a sum of harmonics: days lengthen and shorten, summer is brighter, the
% orbit's shape makes one season longer than another, and precession moves
% perihelion slowly through the seasons. A model that uses it also defines
%   year_length(Y).    time units per orbit
%   tilt(A).           axial tilt, radians (Earth 0.41)
%   eccentricity(E).   orbit eccentricity (Earth 0.017)
%   precession(P).     time units for perihelion to circle the seasons
%   latitude(L).       radians (0 equator, 0.9 Scotland)
% Steps:
%   mean anomaly  M = 2 pi t / Y
%   season angle  M + 2 E sin M (equation of centre) + 2 pi t / P (precession)
%   declination   sin(dec) = sin(A) sin(season angle)
%   elevation     sin(elev) = sin(L) sin(dec) - cos(L) cos(dec) cos(H)
%   brightness    max(0, sin(elev)), times (1 + E cos M)^2 for distance from
%                 the star, divided by (1 + E)^2 so the bound is 1.
sunlight(T, min(1, max(0, Elev)) * (1 + E * cos(M))**2 / (1 + E)**2) :-
    year_length(Y), tilt(A), eccentricity(E), precession(P), latitude(L),
    SinA is sin(A), SinL is sin(L), CosL is cos(L),
    hour_angle(T, H),
    M = 2 * pi * T / Y,
    SinDec = SinA * sin(M + 2 * E * sin(M) + 2 * pi * T / P),
    Elev = SinL * SinDec - CosL * sqrt(1 - SinDec**2) * cos(H).

basis(sun, T, S) :- sunlight(T, S).
