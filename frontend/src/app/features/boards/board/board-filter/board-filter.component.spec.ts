import { of } from 'rxjs';
import { HalResource } from 'core-app/features/hal/resources/hal-resource';
import { ApiV3Filter } from 'core-app/shared/helpers/api-v3/api-v3-filter-builder';
import { BoardFilterComponent } from './board-filter.component';
import { BoardFiltersService } from './board-filters.service';

interface TestOption {
  identifier?:string;
  label:string;
  key:string;
}

describe('BoardFilterComponent assignee quick filter ordering', () => {
  const principal = (id:string, name:string, type:'User'|'Group' = 'User'):HalResource =>
    ({ id, name, _type: type } as unknown as HalResource);

  // assigneeFilterOptions only uses pure prototype helpers, so we can exercise
  // it without the (large) DI constructor.
  const orderOptions = (assignees:HalResource[], currentUserId:string|null):TestOption[] => {
    const component = Object.create(BoardFilterComponent.prototype) as BoardFilterComponent;
    return (component as unknown as {
      assigneeFilterOptions(a:HalResource[], id:string|null):TestOption[];
    }).assigneeFilterOptions(assignees, currentUserId);
  };

  it('pins the current user to the top, keeping the order of the rest', () => {
    const assignees = [
      principal('8', 'Aaron'),
      principal('154', 'Shanjian'),
      principal('33', 'Bin'),
    ];

    const labels = orderOptions(assignees, '154').map((option) => option.label);

    expect(labels).toEqual(['Shanjian', 'Aaron', 'Bin']);
  });

  it('keeps the current user first when already at the top', () => {
    const assignees = [principal('154', 'Shanjian'), principal('8', 'Aaron')];

    const labels = orderOptions(assignees, '154').map((option) => option.label);

    expect(labels).toEqual(['Shanjian', 'Aaron']);
  });

  it('leaves the order unchanged when no current user is known', () => {
    const assignees = [principal('8', 'Aaron'), principal('33', 'Bin')];

    const labels = orderOptions(assignees, null).map((option) => option.label);

    expect(labels).toEqual(['Aaron', 'Bin']);
  });

  it('leaves the order unchanged when the current user is not assignable', () => {
    const assignees = [principal('8', 'Aaron'), principal('33', 'Bin')];

    const labels = orderOptions(assignees, '999').map((option) => option.label);

    expect(labels).toEqual(['Aaron', 'Bin']);
  });

  it('excludes groups and other non-user principals', () => {
    const assignees = [principal('8', 'Aaron'), principal('241', 'all_users', 'Group')];

    const identifiers = orderOptions(assignees, null).map((option) => option.identifier);

    expect(identifiers).toEqual(['8']);
  });
});

describe('BoardFilterComponent#initializeQuickFilters', () => {
  // The options load after an awaited HAL request that resolves outside Angular's
  // change detection, under OnPush ancestors that would otherwise skip a re-render
  // (regression: PRs #74/#75, "board quick filters not rendering"/"detect changes").
  // Exercised directly on the prototype (as above) to avoid the large DI constructor.
  const buildComponent = (assignees:HalResource[], versions:HalResource[]) => {
    const detectChanges = jasmine.createSpy('detectChanges');
    const component = Object.create(BoardFilterComponent.prototype) as BoardFilterComponent;
    Object.assign(component, {
      text: {
        assignee_all: 'All assignees',
        assignee_unassigned: 'Unassigned',
        version_all: 'All versions',
        version_none: 'No version',
      },
      componentDestroyed: false,
      boardActions: {
        get: (key:string) => ({
          loadAvailable: () => of(key === 'assignee' ? assignees : versions),
        }),
      },
      currentUserService: { user$: of({ id: '1' }) },
      syncQuickFilterSelections: () => undefined,
      cdRef: { detectChanges },
    });
    return { component, detectChanges };
  };

  const principal = (id:string, name:string):HalResource => ({ id, name, _type: 'User' } as unknown as HalResource);

  it('triggers change detection after the loaded options are applied', async () => {
    const { component, detectChanges } = buildComponent([principal('8', 'Aaron')], [principal('12', 'Sprint 1')]);

    await (component as unknown as { initializeQuickFilters():Promise<void> }).initializeQuickFilters();

    expect(component.assigneeOptions.map((o) => o.label)).toEqual(['All assignees', 'Unassigned', 'Aaron']);
    expect(component.versionOptions.map((o) => o.label)).toEqual(['All versions', 'No version', 'Sprint 1']);
    expect(detectChanges).toHaveBeenCalledTimes(1);
  });

  it('does not touch change detection once the component has been destroyed', async () => {
    const { component, detectChanges } = buildComponent([principal('8', 'Aaron')], []);
    component.componentDestroyed = true;

    await (component as unknown as { initializeQuickFilters():Promise<void> }).initializeQuickFilters();

    expect(detectChanges).not.toHaveBeenCalled();
  });
});

describe('BoardFilterComponent "include reviews" quick filter', () => {
  const statusFilter:ApiV3Filter = { status: { operator: 'o', values: [] } };
  const roy = { key: 'id:7', label: 'Roy', operator: '=' as const, values: ['7'], identifier: '7' };
  const assigneeOptions = [
    { key: '__all__', label: 'All assignees', operator: 'all' as const, values: [] },
    { key: '__none__', label: 'Unassigned', operator: '!*' as const, values: [] },
    roy,
  ];

  let boardFilters:BoardFiltersService;
  let component:BoardFilterComponent;
  let stored:Record<string, string>;
  let originalOpenProject:unknown;

  // Built on the prototype (as above) to avoid the large DI constructor, with a
  // real BoardFiltersService so the applied filters can be checked.
  const buildComponent = (persisted:ApiV3Filter[] = [statusFilter]) => {
    boardFilters = new BoardFiltersService();
    boardFilters.initialize(persisted);
    component = Object.create(BoardFilterComponent.prototype) as BoardFilterComponent;
    Object.assign(component, {
      boardFilters,
      assigneeOptions,
      versionOptions: [],
      selectedAssignee: '__all__',
      selectedVersion: '__all__',
      includeReviews: false,
    });
  };

  beforeEach(() => {
    stored = {};
    originalOpenProject = (window as unknown as { OpenProject:unknown }).OpenProject;
    (window as unknown as { OpenProject:unknown }).OpenProject = {
      guardedLocalStorage: (key:string, value?:string) => {
        if (value === undefined) {
          return stored[key];
        }
        stored[key] = value;
        return undefined;
      },
    };
    buildComponent();
  });

  afterEach(() => {
    (window as unknown as { OpenProject:unknown }).OpenProject = originalOpenProject;
  });

  it('filters on the assignee alone when reviews are not included', () => {
    component.onAssigneeQuickFilterChange('id:7');

    expect(boardFilters.current).toEqual([statusFilter, { assignee: { operator: '=', values: ['7'] } }]);
  });

  it('filters on assignee or reviewer when reviews are included', () => {
    component.includeReviews = true;
    component.onAssigneeQuickFilterChange('id:7');

    expect(boardFilters.current).toEqual([statusFilter, { assigneeOrReviewer: { operator: '=', values: ['7'] } }]);
  });

  it('keeps "Unassigned" on the assignee alone', () => {
    component.includeReviews = true;
    component.onAssigneeQuickFilterChange('__none__');

    expect(boardFilters.current).toEqual([statusFilter, { assignee: { operator: '!*', values: [] } }]);
  });

  it('switches the filter of a picked person when the box is toggled, and remembers the choice', () => {
    component.onAssigneeQuickFilterChange('id:7');

    component.onIncludeReviewsChange(true);

    expect(boardFilters.current).toEqual([statusFilter, { assigneeOrReviewer: { operator: '=', values: ['7'] } }]);
    expect(stored['openProject-boardQuickFilters-includeReviews']).toBe('true');

    component.onIncludeReviewsChange(false);

    expect(boardFilters.current).toEqual([statusFilter, { assignee: { operator: '=', values: ['7'] } }]);
    expect(stored['openProject-boardQuickFilters-includeReviews']).toBe('false');
  });

  it('does not reload the board when toggled without a picked person', () => {
    const putValue = spyOn(boardFilters.filters, 'putValue').and.callThrough();

    component.onIncludeReviewsChange(true);

    expect(putValue).not.toHaveBeenCalled();
    expect(component.includeReviews).toBeTrue();
  });

  it('overrides an assignee filter saved on the board', () => {
    buildComponent([statusFilter, { assignee: { operator: '=', values: ['5'] } }]);
    component.includeReviews = true;

    component.onAssigneeQuickFilterChange('id:7');

    expect(boardFilters.current).toEqual([statusFilter, { assigneeOrReviewer: { operator: '=', values: ['7'] } }]);
  });

  it('reflects the applied filter in the dropdown and the box', () => {
    const sync = () => (component as unknown as { syncQuickFilterSelections():void }).syncQuickFilterSelections();

    boardFilters.setTemporary('assigneeOrReviewer', { assigneeOrReviewer: { operator: '=', values: ['7'] } });
    sync();

    expect(component.selectedAssignee).toBe('id:7');
    expect(component.includeReviews).toBeTrue();

    boardFilters.setTemporary('assignee', { assignee: { operator: '=', values: ['7'] } }, ['assigneeOrReviewer']);
    sync();

    expect(component.selectedAssignee).toBe('id:7');
    expect(component.includeReviews).toBeFalse();

    component.includeReviews = true;
    boardFilters.setTemporary('assignee', null, ['assigneeOrReviewer']);
    sync();

    expect(component.selectedAssignee).toBe('__all__');
    expect(component.includeReviews).toBeTrue();
  });
});
