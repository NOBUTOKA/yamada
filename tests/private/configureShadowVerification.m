function [enabled, previous] = configureShadowVerification(profile, areas)
% configureShadowVerification Turn fast-path shadow verification on for the profiles that check it.
%   ENABLED = configureShadowVerification(PROFILE, AREAS) enables
%   yamada.validation.ShadowVerification for the full profile, for tag runs, for
%   area runs that include the model or generation area, or for any profile when the
%   environment variable YAMADA_SHADOW is "1", and disables it otherwise. The
%   coordinator, every batch worker, and each full-suite partition call it with
%   the same request, so they agree on the switch.
%   PREVIOUS is the switch before the call, which the caller restores.

arguments (Input)
    profile (1, 1) string
    areas (1, :) string
end
arguments (Output)
    enabled (1, 1) logical
    previous (1, 1) logical
end

enabled = string(getenv("YAMADA_SHADOW")) == "1" || ~ismember(profile, ["quick", "area"]) || ...
    (profile == "area" && any(ismember(areas, ["model", "generation"])));
previous = yamada.validation.ShadowVerification.enable(enabled);
end

%{
Copyright (C) 2026-2027 Nobuto Kaitoh

This file is part of yamada.

yamada is free software: you can redistribute it and/or modify
it under the terms of the GNU General Public License as published by
the Free Software Foundation, either version 3 of the License, or
(at your option) any later version.

yamada is distributed in the hope that it will be useful,
but WITHOUT ANY WARRANTY; without even the implied warranty of
MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the
GNU General Public License for more details.

You should have received a copy of the GNU General Public License
along with yamada. If not, see <https://www.gnu.org/licenses/>.
%}
