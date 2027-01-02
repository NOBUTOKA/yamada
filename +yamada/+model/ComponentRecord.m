classdef ComponentRecord < handle
    % ComponentRecord Represent one UI component without hard-coded UI types.
    %   This handle class owns component identity, hierarchy links, creation data,
    %   property entries, and source metadata. Component-specific rules belong to
    %   ComponentRegistry rather than this record.
    %
    %   Example:
    %       label = yamada.model.ComponentRecord( ...
    %           "label-1", "StatusLabel", "uilabel", ...
    %           "matlab.ui.control.Label", "generated");
    %       text = label.getProperty("Text");

    properties (SetAccess = private)
        % Id - Stable identity used for hierarchy and source associations.
        Id string = ""
        % Factory - MATLAB UI factory function used to create the component.
        Factory string = ""
        % DeclaredType - MATLAB class declared for the generated app property.
        DeclaredType string = ""
        % Origin - Provenance label such as generated or parsed.
        Origin string = "generated"
        % Children - Ordered stable identities of direct child components.
        Children string = strings(1, 0)
        % Properties - Ordered yamada.model.PropertyEntry handle objects.
        Properties yamada.model.PropertyEntry = yamada.model.PropertyEntry.empty
    end

    % Each property below names the classes that write it. Parsers, factories,
    % and operations write a record before it joins a document; once attached,
    % only the document and the source publication steps change it, so no
    % holder of a record can rename or rebind it outside an edit.

    properties (SetAccess = {?yamada.model.DocumentModel, ?matlab.unittest.TestCase})
        % Name - Editable MATLAB property name for the component.
        Name string = ""
    end

    properties (SetAccess = {?yamada.model.DocumentModel, ?yamada.source.AppSourceParser, ...
            ?yamada.model.SubtreeSnapshot, ?yamada.model.operation.SubtreeEdit, ?matlab.unittest.TestCase})
        % IsEditable - Whether the component can be changed by the editor.
        IsEditable logical = true
    end

    properties (SetAccess = ?yamada.model.SubtreeSnapshot)
        % Diagnostics - Diagnostics currently associated with this component.
        Diagnostics yamada.model.Diagnostic = yamada.model.Diagnostic.empty
    end

    properties (SetAccess = {?yamada.model.DocumentModel, ?yamada.source.AppSourceParser, ...
            ?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLocationUpdate, ...
            ?yamada.model.SubtreeSnapshot, ?matlab.unittest.TestCase})
        % SourceSpans - Named source locations retained from parsed code.
        SourceSpans struct = struct("Declaration", omal.SourceSpan.empty, "Creation", omal.SourceSpan.empty)
    end

    properties (SetAccess = {?yamada.model.DocumentModel, ?yamada.source.AppSourceParser, ...
            ?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLocationUpdate, ...
            ?yamada.model.SubtreeSnapshot, ?yamada.model.operation.SubtreeEdit, ?matlab.unittest.TestCase})
        % Metadata - Extensible component-specific data not interpreted by the model.
        Metadata struct = struct()
    end

    properties (SetAccess = {?yamada.model.DocumentModel, ?yamada.model.SubtreeSnapshot, ?yamada.model.SourceLiteralTransaction})
        % ParentId - Stable identity of the parent component, or empty for a root.
        %   Documents own hierarchy writes; snapshots and literal transactions
        %   only link detached records they construct.
        ParentId string = ""
    end

    properties (Dependent, SetAccess = private)
        % Settings - Independent values read through this owner's slots in the canonical document store.
        Settings yamada.model.PropertySetting
    end

    properties (Dependent, SetAccess = {?yamada.source.AppSourceParser, ?yamada.model.NewAppFactory, ...
            ?yamada.model.operation.ComponentEdit, ?yamada.model.operation.SubtreeEdit, ...
            ?yamada.model.SourceLiteralTransaction, ?yamada.model.SubtreeSnapshot, ?matlab.unittest.TestCase})
        % CreationArguments - Factory arguments projected from source settings and requested values.
        CreationArguments cell
    end

    properties (Access = private)
        InputClock yamada.model.InputChangeClock = yamada.model.InputChangeClock.empty
        StructureClock yamada.model.InputChangeClock = yamada.model.InputChangeClock.empty
        CreationArgumentData cell = {}
        SettingStore yamada.model.SourceSettingStore = yamada.model.SourceSettingStore.empty
        SettingSlots double = zeros(1, 0)
        SettingData yamada.model.PropertySetting = yamada.model.PropertySetting.empty
        SettingView yamada.model.PropertySetting = yamada.model.PropertySetting.empty
        SettingViewRevision uint64 = intmax("uint64")
    end

    methods (Access = ?yamada.model.DocumentModel)
        function bindInputClock(obj, clock)
            % bindInputClock Track owned writes without retaining the owning document.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                clock (1, 1) yamada.model.InputChangeClock
            end
            if ~isempty(obj.InputClock)
                if obj.InputClock ~= clock
                    obj.InputClock.disable();
                    clock.disable();
                end
                return
            end
            obj.InputClock = clock;
            for entry = reshape(obj.Properties, 1, []), entry.bindInputClock(clock); end
        end
    end

    methods (Access = ?yamada.model.DocumentModel)
        function bindStructureClock(obj, clock)
            % bindStructureClock Report later hierarchy writes to the document that last adopted this record.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                clock (1, 1) yamada.model.InputChangeClock
            end
            % A record adopted by another document invalidates its previous owner's structure.
            if ~isempty(obj.StructureClock) && obj.StructureClock ~= clock, obj.StructureClock.touch(); end
            obj.StructureClock = clock;
        end

        function bindSettingStore(obj, store)
            % bindSettingStore Move detached value records into one acyclic document-owned canonical table.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                store (1, 1) yamada.model.SourceSettingStore
            end
            if ~isempty(obj.SettingStore), return, end
            before = obj.SettingData;
            obj.SettingSlots = store.replace(obj.Id, zeros(1, 0), before);
            obj.rebindSettingReferences(before, store.get(obj.SettingSlots));
            obj.SettingStore = store;
            obj.SettingData = yamada.model.PropertySetting.empty;
            obj.SettingViewRevision = intmax("uint64");
        end

        function rebindSettingReferences(obj, before, after)
            % rebindSettingReferences Retarget property projections when detached records receive canonical IDs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                before yamada.model.PropertySetting
                after yamada.model.PropertySetting
            end
            for entry = obj.Properties
                for field = ["SourceSettingId", "PendingSettingId"]
                    if ~isfield(entry.Metadata, field), continue, end
                    index = find(string({before.Id}) == string(entry.Metadata.(field)), 1);
                    if ~isempty(index), entry.Metadata.(field) = after(index).Id; end
                end
            end
        end

        function detachSettingStore(obj, store)
            % detachSettingStore Preserve removed components as independent values for structural history.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                store (1, 1) yamada.model.SourceSettingStore
            end
            if isempty(obj.SettingStore) || obj.SettingStore ~= store, return, end
            obj.SettingData = store.get(obj.SettingSlots);
            store.replace(obj.Id, obj.SettingSlots, yamada.model.PropertySetting.empty);
            obj.SettingSlots = zeros(1, 0);
            obj.SettingStore = yamada.model.SourceSettingStore.empty;
            obj.SettingView = yamada.model.PropertySetting.empty;
            obj.SettingViewRevision = intmax("uint64");
        end

        function result = usesSettingStore(obj, store)
            % usesSettingStore Reject shared component ownership instead of stealing another document's storage.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                store (1, 1) yamada.model.SourceSettingStore
            end
            arguments (Output)
                result (1, 1) logical
            end
            result = ~isempty(obj.SettingStore) && obj.SettingStore == store;
        end

        function values = projectedSettings(obj, projection)
            % projectedSettings Select this owner's prepared value records using stable slot indexes.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                projection (1, 1) struct
            end
            arguments (Output)
                values (1, 1) struct
            end
            values = struct("Before", projection.Before(obj.SettingSlots), "After", projection.After(obj.SettingSlots));
        end
    end

    methods (Access = {?yamada.model.SourceLocationUpdate, ?yamada.model.SourceLiteralTransaction, ?yamada.model.DocumentModel})
        function applyProjectedSettings(obj, settings)
            % applyProjectedSettings Adopt transaction-validated value records without reconstructing unchanged payloads.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                settings yamada.model.PropertySetting
            end
            obj.Settings = settings;
        end
    end

    methods (Access = ?yamada.model.DocumentSnapshot)
        function state = captureEditState(obj)
            % captureEditState Return every owned field as values for a failed-edit restore.
            %   Properties keeps the original entry handles, which the snapshot
            %   restores separately, so views holding an entry still read it.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                state (1, 1) struct
            end
            state = struct("Id", obj.Id, "Factory", obj.Factory, "DeclaredType", obj.DeclaredType, ...
                "Origin", obj.Origin, "Children", obj.Children, "Properties", obj.Properties, ...
                "Name", obj.Name, "IsEditable", obj.IsEditable, "Diagnostics", obj.Diagnostics, ...
                "SourceSpans", obj.SourceSpans, "Metadata", obj.Metadata, "ParentId", obj.ParentId, ...
                "InputClock", obj.InputClock, "StructureClock", obj.StructureClock, ...
                "CreationArgumentData", {obj.CreationArgumentData}, "SettingStore", obj.SettingStore, ...
                "SettingSlots", obj.SettingSlots, "SettingData", obj.SettingData);
        end

        function restoreEditState(obj, state, clock)
            % restoreEditState Write captured fields back, including the store binding or detached values.
            %   clock replaces the captured input clock when the transaction
            %   replaced a clock that the failed edit disabled. The setting store
            %   is restored by the snapshot, so only this owner's slots return here.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                state (1, 1) struct
                clock yamada.model.InputChangeClock {mustBeScalarOrEmpty}
            end

            % Attach clocks first; restored entries already carry the same input clock.
            obj.InputClock = clock;
            obj.StructureClock = state.StructureClock;
            obj.SettingStore = state.SettingStore;
            obj.SettingSlots = state.SettingSlots;
            obj.SettingData = state.SettingData;
            obj.SettingView = yamada.model.PropertySetting.empty;
            obj.SettingViewRevision = intmax("uint64");

            % Owned values.
            for field = ["Id", "Factory", "DeclaredType", "Origin", "Children", "Properties", "Name", ...
                    "IsEditable", "Diagnostics", "SourceSpans", "Metadata", "ParentId", "CreationArgumentData"]
                obj.(field) = state.(field);
            end
        end
    end

    methods (Access = private)
        function noteStructure(obj)
            % noteStructure Advance the owning document's structure revision after a hierarchy write.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
            end
            % Detached records under construction have no owning document yet.
            if ~isempty(obj.StructureClock), obj.StructureClock.touch(); end
        end

        function noteInput(obj)
            % noteInput Notify the token only after evaluation has attached it to a complete object.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
            end
            % Construction and materialization run without an attached token.
            if ~isempty(obj.InputClock), obj.InputClock.touch(); end
        end

        function noteInputCollection(obj, value)
            % noteInputCollection Attach new owned records before recording their collection write.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value yamada.model.PropertyEntry
            end
            if isempty(obj.InputClock), return, end
            for item = reshape(value, 1, []), item.bindInputClock(obj.InputClock); end
            obj.InputClock.touch();
        end
    end

    methods
        function result = isReleaseUnavailable(obj)
            % isReleaseUnavailable Identify a source-only node outside the runtime catalog or hierarchy.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                result (1, 1) logical
            end

            result = isfield(obj.Metadata, "UnavailableRelease");
        end

        function set.Id(obj, value)
            % set.Id Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.Id = value;
            obj.noteInput();
        end

        function set.Factory(obj, value)
            % set.Factory Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.Factory = value;
            obj.noteInput();
        end

        function set.DeclaredType(obj, value)
            % set.DeclaredType Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.DeclaredType = value;
            obj.noteInput();
        end

        function set.Origin(obj, value)
            % set.Origin Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.Origin = value;
            obj.noteInput();
        end

        function set.Children(obj, value)
            % set.Children Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.Children = value;
            obj.noteInput();
            obj.noteStructure();
        end

        function set.Properties(obj, value)
            % set.Properties Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.Properties = value;
            obj.noteInputCollection(obj.Properties);
        end

        function value = get.Settings(obj)
            % get.Settings Read a value view without serializing or exposing shared mutable Setting instances.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                value yamada.model.PropertySetting
            end
            if isempty(obj.SettingStore)
                value = obj.SettingData;
            else
                revision = obj.SettingStore.Revision;
                if obj.SettingViewRevision ~= revision
                    obj.SettingView = obj.SettingStore.Records(obj.SettingSlots);
                    obj.SettingViewRevision = revision;
                end
                value = obj.SettingView;
            end
        end

        function set.Settings(obj, value)
            % set.Settings Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            if isempty(obj.SettingStore)
                obj.SettingData = value;
            else
                obj.SettingSlots = obj.SettingStore.replace(obj.Id, obj.SettingSlots, value);
                obj.rebindSettingReferences(value, obj.SettingStore.get(obj.SettingSlots));
            end
            obj.noteInput();
        end

        function set.Name(obj, value)
            % set.Name Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.Name = value;
            obj.noteInput();
        end

        function set.ParentId(obj, value)
            % set.ParentId Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.ParentId = value;
            obj.noteInput();
            obj.noteStructure();
        end

        function set.IsEditable(obj, value)
            % set.IsEditable Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.IsEditable = value;
            obj.noteInput();
        end

        function set.SourceSpans(obj, value)
            % set.SourceSpans Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.SourceSpans = value;
            obj.noteInput();
        end

        function set.Metadata(obj, value)
            % set.Metadata Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.Metadata = value;
            obj.noteInput();
        end

        function set.CreationArgumentData(obj, value)
            % set.CreationArgumentData Track assignments that affect semantic evaluation inputs.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                value
            end
            obj.CreationArgumentData = value;
            obj.noteInput();
        end

        function records = settingSnapshot(obj)
            % settingSnapshot Serialize all immutable occurrences for reversible document operations.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                records (1, :) struct
            end

            records = struct("Path", {}, "Value", {}, "Location", {});
            for setting = obj.Settings
                records(end + 1) = setting.toStruct(); %#ok<AGROW>
            end
        end

        function factoryArguments = get.CreationArguments(obj)
            % get.CreationArguments Project constructor values without a second mutable source owner.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
            end
            arguments (Output)
                factoryArguments cell
            end

            factoryArguments = obj.CreationArgumentData;
            for setting = obj.Settings
                index = setting.FactoryArgumentIndex;
                if index == 0, continue, end
                value = setting.LiteralValue;
                entry = obj.getProperty(setting.Path);
                if ~isempty(entry) && entry.ValueKind == "literal" && ...
                        isfield(entry.Metadata, "SourceSettingId") && entry.Metadata.SourceSettingId == setting.Id
                    value = entry.LiteralValue;
                end
                factoryArguments{index} = value;
            end
        end

        function set.CreationArguments(obj, values)
            % set.CreationArguments Initialize legacy factory inputs before source occurrences exist.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                values cell
            end

            if any(string({obj.Settings.Method}) ~= "generated")
                error("yamada:ComponentRecord:SourceOwnedArguments", ...
                    "Parsed constructor values must be edited through their property settings.");
            end
            obj.CreationArgumentData = values;
        end

        function settings = getSettings(obj, path)
            % getSettings Return a property's original occurrences with the last at the end.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                path (1, 1) string
            end
            arguments (Output)
                settings yamada.model.PropertySetting
            end

            values = obj.Settings;
            settings = values(string({values.Path}) == path);
        end

        function obj = ComponentRecord(id, name, factory, declaredType, origin)
            % ComponentRecord Create an extensible intermediate component record.
            arguments (Input)
                id string = ""
                name string = ""
                factory string = ""
                declaredType string = ""
                origin string = "generated"
            end
            arguments (Output)
                obj (1, 1) yamada.model.ComponentRecord
            end

            % Preserve property defaults for the no-input constructor.
            if nargin == 0
                return
            end

            % Store identity and source-origin fields in the shared string form.
            obj.Id = id;
            obj.Name = name;
            obj.Factory = factory;
            obj.DeclaredType = declaredType;
            obj.Origin = origin;
        end

        function entry = getProperty(obj, path)
            % getProperty Find a property entry by path, or return empty.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                path string
            end
            arguments (Output)
                entry yamada.model.PropertyEntry
            end

            % Preserve insertion order while performing the path lookup.
            entry = yamada.model.PropertyEntry.empty;
            for index = 1:numel(obj.Properties)
                candidate = obj.Properties(index);
                if candidate.Path == path
                    entry = candidate;
                    return
                end
            end
        end
    end

    methods (Access = {?yamada.model.DocumentModel, ?yamada.model.SourceLiteralTransaction, ?yamada.model.SubtreeSnapshot, ?matlab.unittest.TestCase})
        % Snapshot restoration rebuilds records that a command or history step owns.
        function restoreProperties(obj, records, options)
            % restoreProperties Replace property handles from independent snapshot records.
            %   By default the records replace the whole collection. With Merge, each
            %   record replaces only the entry at its path, so the handles of other
            %   properties survive.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                records struct
                options.Merge (1, 1) logical = false
            end

            % Build every replacement before updating the live collection.
            entries = yamada.model.PropertyEntry.empty;
            for record = records
                entry = yamada.model.PropertyEntry(record.Path, record.LiteralValue, record.Origin);
                if record.ValueKind == "expression"
                    entry.setSourceExpression(record.SourceExpression);
                elseif record.ValueKind ~= "literal"
                    error("yamada:ComponentRecord:InvalidSnapshot", "Unsupported property storage kind.");
                end
                entry.SourceSpan = record.SourceSpan;
                entry.Metadata = record.Metadata;
                entry.Diagnostics = record.Diagnostics;
                entries(end + 1) = entry; %#ok<AGROW>
            end
            if ~options.Merge
                obj.Properties = entries;
                return
            end

            % Replace or append one path at a time, keeping unrelated handles.
            properties = obj.Properties;
            for entry = entries
                index = find(string({properties.Path}) == entry.Path, 1);
                if isempty(index), properties(end + 1) = entry; else, properties(index) = entry; end %#ok<AGROW>
            end
            obj.Properties = properties;
        end

        function restoreSettings(obj, records)
            % restoreSettings Restore immutable source occurrences without changing pending values.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                records struct
            end

            settings = yamada.model.PropertySetting.empty;
            for record = records
                settings(end + 1) = yamada.model.PropertySetting( ...
                    record.Path, record.Value, record.Location); %#ok<AGROW>
            end
            obj.Settings = settings;
        end
    end

    methods (Access = {?yamada.model.DocumentModel, ?yamada.source.AppSourceParser, ?matlab.unittest.TestCase})
        % Parsed occurrences enter a record only while its source is read.
        function recordSetting(obj, setting)
            % recordSetting Append a parsed occurrence and refresh the current value projection.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                setting (1, 1) yamada.model.PropertySetting
            end

            % Original occurrences and editable requested values have distinct owners.
            if any([obj.Settings.Id] == setting.Id)
                id = yamada.model.SettingIdAllocator.temporary();
                setting = setting.withIdentity(id, setting.SourceSnapshotId);
            end
            obj.Settings(end + 1) = setting;
            setting = obj.Settings(end);
            entry = obj.getProperty(setting.Path);
            if isempty(entry)
                entry = yamada.model.PropertyEntry(setting.Path, [], obj.Origin);
                obj.Properties(end + 1) = entry;
            end
            entry.applySourceSetting(setting);
        end
    end

    methods (Access = {?yamada.model.DocumentModel, ?yamada.model.SourceLiteralTransaction, ?yamada.model.SourceLiteralBatchTransaction, ?matlab.unittest.TestCase})
        % Source bindings are published only after the new source text is validated.
        function synchronizeSourceSettings(obj, settings, factoryArguments)
            % synchronizeSourceSettings Publish validated current source bindings while retaining live property handles.
            %   The values follow the order in which the settings first name
            %   their paths, as in a parse, so a value that leaves and returns
            %   takes its earlier place.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                settings yamada.model.PropertySetting
                factoryArguments cell
            end
            % Drop projections only when their last owned source occurrence disappeared.
            paths = string({settings.Path});
            for index = numel(obj.Properties):-1:1
                entry = obj.Properties(index);
                if ~any(paths == entry.Path)
                    obj.Properties(index) = [];
                end
            end
            obj.CreationArgumentData = factoryArguments;
            obj.Settings = settings;
            settings = obj.Settings;
            for setting = settings
                entry = obj.getProperty(setting.Path);
                if isempty(entry)
                    entry = yamada.model.PropertyEntry(setting.Path, [], obj.Origin);
                    obj.Properties(end + 1) = entry;
                end
                entry.applySourceSetting(setting);
                if isfield(entry.Metadata, "PendingSettingId")
                    entry.Metadata = rmfield(entry.Metadata, "PendingSettingId");
                end
            end
            [~, first] = unique(paths, "stable");
            [~, order] = ismember(paths(first), string({obj.Properties.Path}));
            if ~issorted(order), obj.Properties = obj.Properties(order); end
        end
    end

    methods (Access = {?yamada.model.DocumentModel, ?yamada.model.NewAppFactory, ?yamada.model.SourceLiteralTransaction, ...
            ?yamada.model.operation.ComponentEdit, ?yamada.model.operation.PropertyEdit, ?yamada.model.operation.SubtreeEdit, ...
            ?matlab.unittest.TestCase})
        % Value writes belong to commands and source binding; a direct write to
        % a published document would leave its source behind.
        function entry = setProperty(obj, path, value)
            % setProperty Add or update an editable property by its full path.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                path string
                value
            end
            arguments (Output)
                entry (1, 1) yamada.model.PropertyEntry
            end

            % Reuse an existing entry so its metadata and source span survive.
            entry = obj.getProperty(path);
            if isempty(entry)
                entry = yamada.model.PropertyEntry(path, value, "generated");
                sequence = 1;
                if ~isempty(obj.Settings), sequence = max([obj.Settings.Sequence]) + 1; end
                setting = yamada.model.PropertySetting(path, value, struct( ...
                    "SourceSnapshotId", "pending:" + obj.Id, "Sequence", sequence));
                obj.Settings(end + 1) = setting;
                setting = obj.Settings(end);
                entry.Metadata.PendingSettingId = setting.Id;
                obj.Properties(end + 1) = entry;
            else
                if ~entry.IsEditable
                    error("yamada:ComponentRecord:ReadOnlyProperty", ...
                        "Property ""%s"" is source-backed and read-only.", path);
                end
                entry.setLiteral(value);
            end
        end

        function removeProperty(obj, path)
            % removeProperty Remove one editable property entry by full path.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                path string
            end

            % Keep removal explicit so undo can restore an absent property state.
            entry = obj.getProperty(path);
            if isempty(entry)
                return
            end
            obj.Properties(obj.Properties == entry) = [];
            pending = string({obj.Settings.Path}) == path & string({obj.Settings.Method}) == "generated";
            obj.Settings(pending) = [];
        end
    end

    methods (Access = {?yamada.model.DocumentModel, ?yamada.model.SubtreeSnapshot})
        function addChild(obj, childId)
            % addChild Append a child identifier unless it is already present.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                childId string
            end

            % Child order is significant for deterministic source generation.
            if ~any(obj.Children == childId)
                obj.Children(end + 1) = childId;
            end
        end

        function removeChild(obj, childId)
            % removeChild Remove one child identifier after a document deletion.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                childId string
            end

            % Keep the ordered hierarchy consistent with the document collection.
            obj.Children(obj.Children == childId) = [];
        end

        function replaceChildren(obj, children)
            % replaceChildren Restore one complete ordered child list in a single write.
            arguments (Input)
                obj (1, 1) yamada.model.ComponentRecord
                children string
            end
            obj.Children = reshape(children, 1, []);
        end
    end

    methods (Static)
        function id = newId()
            % newId Create an opaque component identity that no document content determines.
            %   Every new, inserted, pasted, and parsed component receives one, so an
            %   identity found in another document never stands for an unrelated
            %   component. A Java random UUID is independent of the MATLAB random
            %   number state, which tests and user code may seed.
            arguments (Output)
                id (1, 1) string
            end

            id = "component-" + string(java.util.UUID.randomUUID());
        end
    end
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
